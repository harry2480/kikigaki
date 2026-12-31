import Domain
import Foundation

/// TailscaleとClaude Codeの状態を、それぞれのプログラムに聞く。
public struct CommandLineServices: ExternalServices {
  private static let timeout: TimeInterval = 10
  private let port: Int
  private let claude: CreditFirstClaude

  public init(port: Int, claude: CreditFirstClaude) {
    self.port = port
    self.claude = claude
  }

  public func checkClaude() async -> CheckResult {
    guard let executable = ExecutableFinder.find(ExecutableFinder.claudeCandidates) else {
      return .init(isOK: false, message: "Claude Codeが見つかりません。翻訳とノートは作れません")
    }
    guard let status = await json(executable, ["auth", "status"]) else {
      return .init(isOK: false, message: "Claudeのログインを確かめられません")
    }
    return Self.claudeResult(status, credit: await claude.creditStatus())
  }

  static func claudeResult(
    _ status: [String: Any], credit: CreditFirstClaude.CreditStatus
  ) -> CheckResult {
    guard status["loggedIn"] as? Bool == true else {
      return credit == .ready
        ? .init(isOK: false, message: "Claudeにログインしていません。APIクレジットが切れると、翻訳とノートが止まります")
        : .init(isOK: false, message: "Claudeにログインしていません。翻訳とノートは後で作ります")
    }
    return switch credit {
    case .noKey: .init(isOK: true, message: "ログイン済み")
    case .ready: .init(isOK: true, message: "ログイン済み。APIクレジットを先に使います")
    case .exhausted: .init(isOK: true, message: "ログイン済み。APIクレジットが切れたか上限のため、サブスクで動いています")
    case .rejected: .init(isOK: false, message: "APIキーが使えません。サブスクで動いています")
    case .slow: .init(isOK: true, message: "ログイン済み。APIの返事が遅いため、サブスクで動いています")
    }
  }

  public func checkTailscale() async -> CheckResult {
    guard let tailscale = ExecutableFinder.find(ExecutableFinder.tailscaleCandidates) else {
      return .init(isOK: false, message: "Tailscaleが見つかりません。スマホからは使えません")
    }
    guard let status = await json(tailscale, ["status", "--json"]),
      let serve = await json(tailscale, ["serve", "status", "--json"])
    else { return .init(isOK: false, message: "Tailscaleの状態を確かめられません") }
    return Self.tailscaleResult(status: status, serve: serve, port: port)
  }

  static func tailscaleResult(
    status: [String: Any], serve: [String: Any], port: Int
  ) -> CheckResult {
    guard status["BackendState"] as? String == "Running" else {
      return .init(isOK: false, message: "Tailscaleにつながっていません。スマホからは使えません")
    }
    let funnel = serve["AllowFunnel"] as? [String: Bool] ?? [:]
    guard !funnel.values.contains(true) else {
      return .init(isOK: false, message: "Funnelでインターネットに公開されています。止めてください")
    }
    let web = serve["Web"] as? [String: Any] ?? [:]
    let proxies = web.values.flatMap { server -> [String] in
      let handlers = (server as? [String: Any])?["Handlers"] as? [String: Any] ?? [:]
      return handlers.values.compactMap { ($0 as? [String: Any])?["Proxy"] as? String }
    }
    guard proxies.contains(where: { $0.hasSuffix(":\(port)") || $0.hasSuffix(":\(port)/") })
    else {
      return .init(isOK: false, message: "Tailscale Serveが設定されていません。スマホからは使えません")
    }
    return .init(isOK: true, message: "つながっています")
  }

  public func tailscaleUser() async -> String? {
    guard let tailscale = ExecutableFinder.find(ExecutableFinder.tailscaleCandidates),
      let status = await json(tailscale, ["status", "--json"])
    else { return nil }
    return Self.user(status)
  }

  static func user(_ status: [String: Any]) -> String? {
    guard let own = status["Self"] as? [String: Any], let id = own["UserID"] as? Int,
      let users = status["User"] as? [String: Any],
      let user = users[String(id)] as? [String: Any]
    else { return nil }
    return user["LoginName"] as? String
  }

  private func json(_ executable: URL, _ arguments: [String]) async -> [String: Any]? {
    guard
      let result = try? await ProcessRunner.run(
        executable, arguments: arguments, environment: ExecutableFinder.environment(),
        directory: FileManager.default.temporaryDirectory, timeout: Self.timeout),
      !result.isTimedOut
    else { return nil }
    return try? JSONSerialization.jsonObject(with: result.output) as? [String: Any]
  }
}
