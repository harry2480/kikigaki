import Domain
import Foundation
import TestSupport
import Testing

@testable import Infrastructure

// 書いたばかりのスクリプトを、ほかのテストの起動と重ねて動かすと失敗することがある
@Suite("claude -p の呼び出し", .serialized)
struct ClaudeCLITests {
  private let directory: TemporaryDirectory

  init() throws { directory = try TemporaryDirectory() }

  /// Claudeの代わりに動くシェルスクリプト。
  private func cli(_ script: String, environment: [String: String] = [:]) throws -> ClaudeCLI {
    let url = directory.url.appendingPathComponent("claude")
    try Data("#!/bin/sh\n\(script)\n".utf8).write(to: url)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    return ClaudeCLI(
      findExecutable: { url },
      baseEnvironment: ["PATH": "/usr/bin:/bin"].merging(environment) { $1 })
  }

  private func request(
    input: String = "本文", schema: String? = nil, timeout: TimeInterval = 10
  ) -> LanguageModelRequest {
    .init(model: .haiku, instructions: "指示", input: input, schema: schema, timeout: timeout)
  }

  @Test("頼んだ側がやめたら、プログラムを止め、サブスクで呼び直さない", .enabled(if: canRunShellScripts))
  func cancels() async throws {
    let cli = try cli("echo x >> \"$0.count\"; exec sleep 20")
    let count = directory.url.appendingPathComponent("claude.count")
    let claude = CreditFirstClaude(cli: cli, findKey: { "key" })
    let request = request(timeout: 20)
    let task = Task { try await claude.respond(to: request) }
    #expect(await eventually { FileManager.default.fileExists(atPath: count.path) })
    let startedAt = ContinuousClock.now
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(ContinuousClock.now - startedAt < .seconds(10))
    #expect(try String(contentsOf: count, encoding: .utf8) == "x\n")
    #expect(await claude.creditStatus() == .ready)
  }

  @Test("安全のための指定をすべて付け、文章は引数に入れない")
  func arguments() {
    let arguments = ClaudeCLI.arguments(for: request(schema: "{}"))
    func value(_ name: String) -> String? {
      arguments.firstIndex(of: name).map { arguments[$0 + 1] }
    }
    #expect(arguments.contains("--tools="))
    #expect(!arguments.contains(""))
    #expect(value("--disallowedTools") == "mcp__*")
    #expect(value("--model") == "haiku")
    #expect(value("--json-schema") == "{}")
    for flag in ["-p", "--strict-mcp-config", "--safe-mode", "--no-session-persistence"] {
      #expect(arguments.contains(flag))
    }
    #expect(!arguments.contains { $0.contains("本文") })
  }

  @Test("文章は標準入力で渡り、APIの鍵は渡らない", .enabled(if: canRunShellScripts))
  func inputAndEnvironment() async throws {
    let cli = try cli(
      #"""
      body=$(cat)
      printf '{"is_error":false,"result":"%s|%s|%s"}' "$body" "$ANTHROPIC_API_KEY" "$KEEP"
      """#, environment: ["ANTHROPIC_API_KEY": "secret", "KEEP": "yes"])
    #expect(try await cli.respond(to: request()) == "本文||yes")
    #expect(try await cli.respond(to: request(), apiKey: "k") == "本文|k|yes")
  }

  /// `stream-json` の1行。
  private static func delta(_ text: String) -> String {
    #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"\#(text)"}}}"#
  }

  @Test("逐次の返事は、できた所までの文章を渡し、最後に全体を返す", .enabled(if: canRunShellScripts))
  func streaming() async throws {
    let cli = try cli(
      """
      echo '{"type":"system","subtype":"init"}'
      echo '{"type":"stream_event","event":{"type":"message_start","message":{}}}'
      echo '\(Self.delta("答えは"))'
      sleep 0.3
      echo '\(Self.delta("42"))'
      echo '{"type":"stream_event","event":{"type":"message_delta","delta":{"stop_reason":"end_turn"}}}'
      echo '{"type":"result","subtype":"success","is_error":false,"result":"答えは42"}'
      """)
    let texts = Locked<[String]>([])
    let request = LanguageModelRequest(
      model: .sonnet, instructions: "指示", input: "本文", timeout: 10,
      onText: { text in texts.withLock { $0.append(text) } })
    #expect(ClaudeCLI.arguments(for: request).contains("stream-json"))
    #expect(try await cli.respond(to: request) == "答えは42")
    #expect(texts.current == ["答えは", "答えは42"])
  }

  @Test("文字の途中で切れて届いても読め、途中で終わったときは答えを失敗の理由に使わない")
  func partialText() {
    let texts = Locked<[String]>([])
    let partial = PartialText { text in texts.withLock { $0.append(text) } }
    let output = Data((Self.delta("network") + "\n" + Self.delta("の話") + "\n").utf8)
    for byte in output { partial.append(Data([byte])) }
    #expect(texts.current == ["network", "networkの話"])
    #expect(PartialText.result(in: output).isEmpty)
    #expect(PartialText.result(in: output + Data("usage limit\n".utf8)) == Data("usage limit".utf8))
  }

  @Test("Claude Codeの中から起動しても、その設定を引き継がない")
  func inheritedEnvironment() {
    let environment = ExecutableFinder.environment(from: [
      "ANTHROPIC_BASE_URL": "https://example.com", "ANTHROPIC_AUTH_TOKEN": "t",
      "CLAUDE_CODE_ENTRYPOINT": "x", "CLAUDECODE": "1", "HOME": "/h", "PATH": "/bin",
    ])
    #expect(Set(environment.keys) == ["HOME", "PATH", "TAILSCALE_BE_CLI"])
  }

  /// キーがあるときと無いときで、違う動きをするClaude。
  private func creditFirst(
    withKey: String, key: String? = "k", now: @escaping @Sendable () -> Date = { Date() }
  ) throws -> CreditFirstClaude {
    let cli = try cli(
      """
      if [ -n "$ANTHROPIC_API_KEY" ]; then
      \(withKey)
      else echo '{"result":"サブスク"}'; fi
      """)
    return CreditFirstClaude(cli: cli, findKey: { key }, now: now)
  }

  @Test("キーがあればAPIを使い、無ければサブスクを使う", .enabled(if: canRunShellScripts))
  func creditFirst() async throws {
    let script = #"echo '{"result":"API"}'"#
    let withKey = try creditFirst(withKey: script)
    #expect(try await withKey.respond(to: request()) == "API")
    #expect(await withKey.creditStatus() == .ready)
    let withoutKey = try creditFirst(withKey: script, key: nil)
    #expect(try await withoutKey.respond(to: request()) == "サブスク")
    #expect(await withoutKey.creditStatus() == .noKey)
  }

  @Test(
    "APIが使えなければサブスクで呼び直す",
    .enabled(if: canRunShellScripts),
    arguments: [
      ("Credit balance is too low", "null", CreditFirstClaude.CreditStatus.exhausted),
      ("", "429", .exhausted),
      ("Invalid API key · Fix external API key", "401", .rejected),
      ("Your ANTHROPIC_API_KEY belongs to a disabled organization", "null", .rejected),
      // 原因が分からない失敗では、次もAPIを先に使う
      ("ほかの失敗", "500", .ready),
    ])
  func fallback(text: String, status: String, expected: CreditFirstClaude.CreditStatus)
    async throws
  {
    let claude = try creditFirst(
      withKey: """
        echo '{"is_error":true,"api_error_status":\(status),"result":"\(text)"}'; exit 1
        """)
    #expect(try await claude.respond(to: request()) == "サブスク")
    #expect(await claude.creditStatus() == expected)
  }

  @Test("クレジットが切れたら15分はサブスクだけを使い、その後にまたAPIを試す", .enabled(if: canRunShellScripts))
  func creditRest() async throws {
    let date = Locked(Date(timeIntervalSince1970: 0))
    let calls = directory.path("calls")
    let claude = try creditFirst(
      withKey: """
        echo x >> '\(calls)'
        if [ $(wc -l < '\(calls)') -eq 1 ]
        then echo '{"is_error":true,"result":"Credit balance is too low"}'; exit 1
        else echo '{"result":"API"}'; fi
        """, now: { date.current })
    #expect(try await claude.respond(to: request()) == "サブスク")
    date.withLock { $0 = Date(timeIntervalSince1970: 899) }
    #expect(try await claude.respond(to: request()) == "サブスク")
    date.withLock { $0 = Date(timeIntervalSince1970: 900) }
    #expect(try await claude.respond(to: request()) == "API")
    #expect(await claude.creditStatus() == .ready)
  }

  @Test("APIの時間切れは待ちを重ねずに失敗とし、やり直しはサブスクで呼ぶ", .enabled(if: canRunShellScripts))
  func creditTimeout() async throws {
    let claude = try creditFirst(withKey: "exec sleep 30")
    await #expect(throws: LanguageModelError.timedOut) {
      try await claude.respond(to: request(timeout: 0.5))
    }
    #expect(try await claude.respond(to: request()) == "サブスク")
  }

  @Test("点検では、ログインとAPIクレジットの状態を合わせて伝える")
  func preflight() {
    func result(_ isLoggedIn: Bool, _ credit: CreditFirstClaude.CreditStatus) -> CheckResult {
      CommandLineServices.claudeResult(["loggedIn": isLoggedIn], credit: credit)
    }
    #expect(result(true, .noKey) == .init(isOK: true, message: "ログイン済み"))
    #expect(result(true, .exhausted).isOK)
    #expect(!result(true, .rejected).isOK)
    #expect(!result(false, .ready).isOK)
  }

  @Test("大きな文章を渡しても詰まらない", .enabled(if: canRunShellScripts))
  func largeInput() async throws {
    let cli = try cli(#"n=$(wc -c); printf '{"result":"%s"}' "$(echo $n)""#)
    let input = String(repeating: "a", count: 1_000_000)
    #expect(try await cli.respond(to: request(input: input)) == "1000000")
  }

  @Test("終わらない処理は時間切れで止める", .enabled(if: canRunShellScripts))
  func timeout() async throws {
    // TERMを無視しても止める
    let cli = try cli("trap '' TERM\nwhile true; do sleep 0.1; done")
    let started = Date()
    await #expect(throws: LanguageModelError.timedOut) {
      try await cli.respond(to: request(timeout: 0.5))
    }
    #expect(Date().timeIntervalSince(started) < 8)
  }

  @Test("決まった形の結果を取り出す", .enabled(if: canRunShellScripts))
  func structured() async throws {
    let cli = try cli(#"echo '{"result":"","structured_output":{"translations":[]}}'"#)
    #expect(try await cli.respond(to: request(schema: "{}")) == #"{"translations":[]}"#)
  }

  @Test(
    "失敗の種類を分ける",
    .enabled(if: canRunShellScripts),
    arguments: [
      (#"{"is_error":true,"result":"You've hit your limit · resets 3pm"}"#, "limit"),
      (#"{"is_error":true,"api_error_status":429,"result":""}"#, "limit"),
      (#"{"is_error":true,"result":"Not logged in · Please run /login"}"#, "login"),
      (#"{"is_error":true,"api_error_status":401,"result":""}"#, "login"),
      (#"{"is_error":true,"result":"API Error: Connection error."}"#, "offline"),
      (#"{"is_error":true,"result":"講演の文章"}"#, "failed"),
      ("壊れた出力", "failed"),
    ])
  func classify(output: String, kind: String) async throws {
    let cli = try cli("cat <<'END'\n\(output)\nEND\nexit 1")
    let error = await #expect(throws: LanguageModelError.self) {
      try await cli.respond(to: request())
    }
    switch kind {
    case "limit": #expect(error == .usageLimit)
    case "login": #expect(error == .notLoggedIn)
    case "offline": #expect(error == .offline)
    default:
      guard case .failed(let reason) = error else {
        Issue.record("ほかの失敗になっていない")
        return
      }
      #expect(!reason.contains("講演の文章"))
    }
  }

  /// 本物のClaudeを呼ぶ。KIKIGAKI_TEST_CLAUDEに実行ファイルの場所を入れたときだけ動く。
  @Test(
    "本物のClaudeから、決まった形の訳が返る",
    .enabled(if: ProcessInfo.processInfo.environment["KIKIGAKI_TEST_CLAUDE"] != nil))
  func real() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["KIKIGAKI_TEST_CLAUDE"])
    let cli = ClaudeCLI(findExecutable: { URL(fileURLWithPath: path) })
    let schema =
      #"{"type":"object","properties":{"text":{"type":"string"}},"required":["text"]}"#
    let response = try await cli.respond(
      to: .init(
        model: .haiku, instructions: "入力を日本語に訳してください。", input: "Good morning.",
        schema: schema, timeout: 60))
    let object = try JSONSerialization.jsonObject(with: Data(response.utf8)) as? [String: String]
    #expect(JapaneseText.isJapanese(object?["text"] ?? ""))
  }

  /// キーが無視されていれば、切り替わらずに成功してしまう。
  @Test(
    "本物のClaudeで、使えないキーを渡すとサブスクに切り替わる",
    .enabled(if: ProcessInfo.processInfo.environment["KIKIGAKI_TEST_CLAUDE"] != nil))
  func realFallback() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["KIKIGAKI_TEST_CLAUDE"])
    let claude = CreditFirstClaude(
      cli: ClaudeCLI(findExecutable: { URL(fileURLWithPath: path) }),
      findKey: { "sk-ant-invalid" })
    let response = try await claude.respond(
      to: .init(
        model: .haiku, instructions: "入力を日本語に訳してください。", input: "Good morning.",
        timeout: 60))
    #expect(JapaneseText.isJapanese(response))
    #expect(await claude.creditStatus() == .rejected)
  }
}

@Suite("外の道具と保存先")
struct SystemTests {
  @Test("Tailscaleの状態から、使えるかを判定する")
  func tailscale() {
    let running: [String: Any] = ["BackendState": "Running"]
    let serve: [String: Any] = [
      "Web": ["host:443": ["Handlers": ["/": ["Proxy": "http://127.0.0.1:8787"]]]]
    ]
    func isOK(_ status: [String: Any], _ serve: [String: Any]) -> Bool {
      CommandLineServices.tailscaleResult(status: status, serve: serve, port: 8787).isOK
    }
    #expect(isOK(running, serve))
    #expect(!isOK(["BackendState": "Stopped"], serve))
    #expect(!isOK(running, [:]))
    #expect(!isOK(running, serve.merging(["AllowFunnel": ["host:443": true]]) { $1 }))
  }

  /// 本物のTailscaleに聞く。KIKIGAKI_TEST_TAILSCALEを入れたときだけ動く。
  @Test(
    "Finderから開いたときの環境でも、本物のTailscaleの状態を読める",
    .enabled(if: ProcessInfo.processInfo.environment["KIKIGAKI_TEST_TAILSCALE"] != nil))
  func realTailscale() async throws {
    let tailscale = try #require(ExecutableFinder.find(ExecutableFinder.tailscaleCandidates))
    let result = try await ProcessRunner.run(
      tailscale, arguments: ["status", "--json"],
      environment: ExecutableFinder.environment(from: ["HOME": ExecutableFinder.home.path]),
      directory: FileManager.default.temporaryDirectory, timeout: 10)
    let status = try JSONSerialization.jsonObject(with: result.output) as? [String: Any]
    #expect(status?["BackendState"] is String)
  }

  @Test("Tailscaleの状態から、このMacの利用者名を読む")
  func user() {
    let status: [String: Any] = [
      "Self": ["UserID": 7], "User": ["7": ["LoginName": "owner@example.com"]],
    ]
    #expect(CommandLineServices.user(status) == "owner@example.com")
    #expect(CommandLineServices.user([:]) == nil)
  }

  @Test("同じ名前のノートがあっても上書きしない")
  func notes() throws {
    let directory = try TemporaryDirectory()
    let store = MarkdownNoteStore(directory: directory.url)
    let talk = Talk(
      id: 1, sessionID: 1, name: "講演", language: .auto, start: .zero, end: nil,
      startedAt: Date(), noteStatus: nil, noteFile: nil)
    let first = try store.save("1", for: talk)
    let second = try store.save("2", for: talk)
    #expect(first != second)
    #expect(try store.read(first) == "1")
    #expect(try store.read(second) == "2")
  }

  @Test("本人の名前は、自分だけが読めるファイルに残る")
  func owner() throws {
    let directory = try TemporaryDirectory()
    let store = FileOwnerStore(folder: try KikigakiFolder(root: directory.url))
    #expect(store.load() == nil)
    try store.save("owner@example.com")
    #expect(store.load() == "owner@example.com")
    #if !os(Windows)
      let attributes = try FileManager.default.attributesOfItem(
        atPath: directory.path("owner.txt"))
      #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    #endif
  }
}
