import Domain
import Foundation

/// `claude -p` を呼ぶ。指定は要件定義の「技術の構成」に従う。
public struct ClaudeCLI: LanguageModel {
  private let findExecutable: @Sendable () -> URL?
  private let baseEnvironment: [String: String]

  public init() {
    self.init(findExecutable: { ExecutableFinder.find(ExecutableFinder.claudeCandidates) })
  }

  init(
    findExecutable: @escaping @Sendable () -> URL?,
    baseEnvironment: [String: String] = ProcessInfo.processInfo.environment
  ) {
    self.findExecutable = findExecutable
    self.baseEnvironment = baseEnvironment
  }

  static func arguments(for request: LanguageModelRequest) -> [String] {
    var arguments = [
      "-p", "--model", request.model.rawValue,
      // 講演の文章に命令があっても実行できないよう、道具をすべて使えなくする
      // 空の値は、1つの引数にまとめて渡す。分けると、Windowsでは空の引数が消えて指定が効かない
      "--tools=", "--strict-mcp-config", "--disallowedTools", "mcp__*",
      "--safe-mode", "--no-session-persistence", "--system-prompt", request.instructions,
    ]
    arguments +=
      request.onText == nil
      ? ["--output-format", "json"]
      : ["--output-format", "stream-json", "--include-partial-messages", "--verbose"]
    if let schema = request.schema { arguments += ["--json-schema", schema] }
    return arguments
  }

  public func respond(to request: LanguageModelRequest) async throws -> String {
    try await respond(to: request, apiKey: nil)
  }

  /// `apiKey` を渡すとAPIの課金、nilならログインしているサブスクで動く。
  func respond(to request: LanguageModelRequest, apiKey: String?) async throws -> String {
    guard let executable = findExecutable() else {
      throw LanguageModelError.failed("Claude Codeが見つかりません")
    }
    // プロジェクトの設定を読まないよう、何も無いフォルダで動かす
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("kikigaki-claude-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    var environment = ExecutableFinder.environment(from: baseEnvironment)
    environment["ANTHROPIC_API_KEY"] = apiKey
    let partial = request.onText.map { PartialText($0) }
    var onOutput: (@Sendable (Data) -> Void)?
    if let partial { onOutput = { partial.append($0) } }
    let result: ProcessResult
    do {
      result = try await ProcessRunner.run(
        executable, arguments: Self.arguments(for: request), input: Data(request.input.utf8),
        environment: environment, directory: directory,
        timeout: request.timeout,
        onOutput: onOutput)
    } catch {
      throw LanguageModelError.failed("Claude Codeを起動できません")
    }
    // 頼んだ側がやめたときは、失敗と数えて呼び直さないようにする
    try Task.checkCancellation()
    if result.isTimedOut { throw LanguageModelError.timedOut }
    return try Self.parse(
      partial == nil ? result.output : PartialText.result(in: result.output),
      exitCode: result.exitCode, isStructured: request.schema != nil)
  }

  private struct Response: Decodable {
    let subtype: String?
    let isError: Bool?
    let apiErrorStatus: Int?
    let result: String?

    enum CodingKeys: String, CodingKey {
      case subtype, result
      case isError = "is_error"
      case apiErrorStatus = "api_error_status"
    }
  }

  static func parse(_ output: Data, exitCode: Int32, isStructured: Bool) throws -> String {
    guard let response = try? JSONDecoder().decode(Response.self, from: output) else {
      // JSONの前に失敗したときは、文章だけが出ることがある
      throw classify(String(decoding: output, as: UTF8.self), status: nil, exitCode: exitCode)
    }
    guard response.isError != true, exitCode == 0 else {
      throw classify(
        response.result ?? "", status: response.apiErrorStatus, exitCode: exitCode)
    }
    if isStructured {
      let object = try JSONSerialization.jsonObject(with: output) as? [String: Any]
      guard let value = object?["structured_output"], JSONSerialization.isValidJSONObject(value)
      else { throw LanguageModelError.failed("決まった形の結果がありません") }
      return String(
        decoding: try JSONSerialization.data(withJSONObject: value), as: UTF8.self)
    }
    guard let text = response.result, !text.isEmpty else {
      throw LanguageModelError.failed("結果が空です")
    }
    return text
  }

  /// 失敗の種類を分ける。文言は版で変わりうるので、番号があれば優先する。
  static func classify(_ text: String, status: Int?, exitCode: Int32) -> LanguageModelError {
    let text = text.lowercased()
    func contains(_ words: [String]) -> Bool { words.contains { text.contains($0) } }
    if status == 401 || status == 403
      || contains([
        "/login", "not logged in", "invalid api key", "authentication", "oauth token",
        "disabled organization", "organization has been disabled",
      ])
    {
      return .notLoggedIn
    }
    if status == 429
      || contains([
        "usage limit", "limit reached", "hit your", "rate limit", "out of extra usage",
        "credit balance", "spend limit",
      ])
    {
      return .usageLimit
    }
    if contains([
      "connection error", "unable to connect", "enotfound", "econnrefused", "econnreset",
      "etimedout", "eai_again", "fetch failed", "network",
    ]) {
      return .offline
    }
    return .failed("Claude Codeが失敗しました(終了コード \(exitCode)、状態 \(status.map(String.init) ?? "なし"))")
  }
}

/// 1行に1つずつ届くJSONから、できた所までの文章を読む。
final class PartialText: @unchecked Sendable {
  private struct Line: Decodable {
    struct Event: Decodable {
      struct Delta: Decodable { let text: String? }
      let type: String
      let delta: Delta?
    }
    let type: String
    let event: Event?
  }

  private static let newline = UInt8(ascii: "\n")

  private let onText: @Sendable (String) -> Void
  // 下の変数には必ずlockを通して触れる
  private let lock = NSLock()
  private var rest = Data()
  private var text = ""

  init(_ onText: @escaping @Sendable (String) -> Void) { self.onText = onText }

  func append(_ data: Data) {
    let latest: String? = lock.withLock {
      rest.append(data)
      let before = text
      // 行の途中までしか届いていなければ、次を待つ
      while let end = rest.firstIndex(of: Self.newline) {
        read(rest[..<end])
        rest = Data(rest[(end + 1)...])
      }
      return text == before ? nil : text
    }
    if let latest { onText(latest) }
  }

  private func read(_ line: Data) {
    guard let event = (try? JSONDecoder().decode(Line.self, from: line))?.event else { return }
    if event.type == "message_start" { text = "" }
    text += event.delta?.text ?? ""
  }

  /// 最後に届く、`--output-format json` と同じ形の結果。
  ///
  /// 結果が無ければ、失敗の種類を見分けるため、JSONではない行だけを返す。答えの文章は含めない。
  static func result(in output: Data) -> Data {
    let lines = output.split(separator: newline)
    let result = lines.last { (try? JSONDecoder().decode(Line.self, from: $0))?.type == "result" }
    return result.map { Data($0) }
      ?? Data(lines.filter { $0.first != UInt8(ascii: "{") }.joined(separator: [newline]))
  }
}
