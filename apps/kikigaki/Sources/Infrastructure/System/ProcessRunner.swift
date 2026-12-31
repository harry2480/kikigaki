import Foundation

struct ProcessResult: Sendable {
  let exitCode: Int32
  let output: Data
  let isTimedOut: Bool
}

/// ほかのプログラムを動かし、時間切れになったら必ず終わらせる。
enum ProcessRunner {
  static func run(
    _ executable: URL, arguments: [String], input: Data = Data(),
    environment: [String: String], directory: URL, timeout: TimeInterval
  ) async throws -> ProcessResult {
    try await withCheckedThrowingContinuation { continuation in
      // 終わるのを待つ間、Swiftの並行処理の限られたスレッドをふさがない
      Thread.detachNewThread {
        continuation.resume(
          with: Result {
            try runBlocking(
              executable, arguments: arguments, input: input, environment: environment,
              directory: directory, timeout: timeout)
          })
      }
    }
  }

  private static func runBlocking(
    _ executable: URL, arguments: [String], input: Data, environment: [String: String],
    directory: URL, timeout: TimeInterval
  ) throws -> ProcessResult {
    // 相手が先に終わっても、書き込みでこのアプリが落ちないようにする
    signal(SIGPIPE, SIG_IGN)
    let process = Process()
    process.executableURL = executable
    process.arguments = arguments
    process.environment = environment
    process.currentDirectoryURL = directory
    let stdin = Pipe()
    let stdout = Pipe()
    process.standardInput = stdin
    process.standardOutput = stdout
    // 文章が含まれうるので、読みも残しもしない
    process.standardError = FileHandle.nullDevice

    let exited = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in exited.signal() }
    try process.run()

    Thread.detachNewThread {
      try? stdin.fileHandleForWriting.write(contentsOf: input)
      try? stdin.fileHandleForWriting.close()
    }
    let collected = OutputCollector()
    let finishedReading = DispatchSemaphore(value: 0)
    Thread.detachNewThread {
      while let data = try? stdout.fileHandleForReading.read(upToCount: 65_536), !data.isEmpty {
        collected.append(data)
      }
      finishedReading.signal()
    }

    let isTimedOut = exited.wait(timeout: .now() + timeout) == .timedOut
    if isTimedOut {
      process.terminate()
      if exited.wait(timeout: .now() + 2) == .timedOut {
        kill(process.processIdentifier, SIGKILL)
        exited.wait()
      }
    }
    // 孫のプログラムが出力を開いたままでも、待ち続けない
    _ = finishedReading.wait(timeout: .now() + 2)
    return ProcessResult(
      exitCode: process.terminationStatus, output: collected.data, isTimedOut: isTimedOut)
  }
}

private final class OutputCollector: @unchecked Sendable {
  // storageには必ずlockを通して触れる
  private let lock = NSLock()
  private var storage = Data()

  func append(_ data: Data) { lock.withLock { storage.append(data) } }
  var data: Data { lock.withLock { storage } }
}

/// 導入したプログラムを探す。.appはシェルの設定を読まないので、PATHに頼らない。
enum ExecutableFinder {
  static var home: URL { FileManager.default.homeDirectoryForCurrentUser }

  static func find(_ candidates: [String]) -> URL? {
    candidates
      .map {
        $0.hasPrefix("~/")
          ? home.appendingPathComponent(String($0.dropFirst(2))) : URL(fileURLWithPath: $0)
      }
      .first { FileManager.default.isExecutableFile(atPath: $0.path) }
  }

  static let claudeCandidates = [
    "~/.local/bin/claude", "~/.claude/local/claude", "/opt/homebrew/bin/claude",
    "/usr/local/bin/claude",
  ]

  static let ffmpegCandidates = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"]

  static let tailscaleCandidates = [
    "/Applications/Tailscale.app/Contents/MacOS/Tailscale", "/opt/homebrew/bin/tailscale",
    "/usr/local/bin/tailscale",
  ]

  /// 呼び出し先に渡す環境。
  ///
  /// Claude Codeの設定はすべて外す。残っていると、課金の先や接続先が変わったり、
  /// 渡したAPIキーが黙って無視されたりする。
  static func environment(
    from base: [String: String] = ProcessInfo.processInfo.environment
  ) -> [String: String] {
    var environment = base.filter { !$0.key.hasPrefix("ANTHROPIC") && !$0.key.hasPrefix("CLAUDE") }
    // Finderから開いたアプリにはターミナルの変数が無い。Tailscaleは、これが無いと
    // コマンドではなくアプリとして動こうとして失敗する
    environment["TAILSCALE_BE_CLI"] = "1"
    let paths = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
    let current = (base["PATH"] ?? "").split(separator: ":").map(String.init)
    environment["PATH"] = (current + paths.filter { !current.contains($0) })
      .joined(separator: ":")
    return environment
  }
}
