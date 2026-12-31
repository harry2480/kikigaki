import Foundation

struct ProcessResult: Sendable {
  let exitCode: Int32
  let output: Data
  let isTimedOut: Bool
}

/// 出力を、もう1つのプログラムの入力につなぐプログラム。
struct Feeder: Sendable {
  let executable: URL
  let arguments: [String]
}

/// ほかのプログラムを動かし、時間切れになるか、呼び出した処理が取り消されたら、必ず終わらせる。
enum ProcessRunner {
  /// - Parameter feeder: 渡すと、`input` の代わりにこの出力を読ませ、一緒に終わらせる。
  ///   どちらかが失敗すれば、0ではない `exitCode` を返す。
  static func run(
    _ executable: URL, arguments: [String], input: Data = Data(), feeder: Feeder? = nil,
    environment: [String: String], directory: URL, timeout: TimeInterval,
    silenceTimeout: TimeInterval? = nil, keepsOutput: Bool = true,
    onOutput: (@Sendable (Data) -> Void)? = nil
  ) async throws -> ProcessResult {
    let watch = ProcessWatch(timeout: timeout, silenceTimeout: silenceTimeout)
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        // 終わるのを待つ間、Swiftの並行処理の限られたスレッドをふさがない
        Thread.detachNewThread {
          continuation.resume(
            with: Result {
              try runBlocking(
                executable, arguments: arguments, input: input, feeder: feeder,
                environment: environment, directory: directory, watch: watch,
                keepsOutput: keepsOutput, onOutput: onOutput)
            })
        }
      }
    } onCancel: {
      watch.cancel()
    }
  }

  private static func runBlocking(
    _ executable: URL, arguments: [String], input: Data, feeder: Feeder?,
    environment: [String: String],
    directory: URL, watch: ProcessWatch, keepsOutput: Bool,
    onOutput: (@Sendable (Data) -> Void)?
  ) throws -> ProcessResult {
    #if os(Windows)
      // Foundationは、空の引数を渡さずに捨てる。指定の意味が変わったまま動かさない
      if arguments.contains("") { throw CocoaError(.featureUnsupported) }
    #else
      // 相手が先に終わっても、書き込みでこのアプリが落ちないようにする
      signal(SIGPIPE, SIG_IGN)
    #endif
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

    process.terminationHandler = { _ in watch.exit() }
    let source = try feeder.map {
      try RunningFeeder($0, output: stdin, environment: environment, directory: directory)
    }
    do { try process.run() } catch {
      source?.stop()
      throw error
    }

    if source == nil {
      Thread.detachNewThread {
        try? stdin.fileHandleForWriting.write(contentsOf: input)
        try? stdin.fileHandleForWriting.close()
      }
    }
    let collected = OutputCollector()
    let finishedReading = DispatchSemaphore(value: 0)
    Thread.detachNewThread {
      let output = stdout.fileHandleForReading
      if let onOutput {
        // `read(upToCount:)` は、たまるまで返らない
        while case let data = output.availableData, !data.isEmpty {
          watch.hear()
          if keepsOutput { collected.append(data) }
          onOutput(data)
        }
      } else {
        while let data = try? output.read(upToCount: 65_536), !data.isEmpty {
          collected.append(data)
        }
      }
      finishedReading.signal()
    }

    let reason = watch.wait()
    if reason != .exited { end(process, watch) }
    // 読む側だけが終わっていれば、渡す側も終わらせる
    let sourceExitCode = source?.stop(waiting: reason == .exited ? 5 : 0) ?? 0
    // 孫のプログラムが出力を開いたままでも、待ち続けない
    _ = finishedReading.wait(timeout: .now() + 2)
    return ProcessResult(
      exitCode: process.terminationStatus == 0 ? sourceExitCode : process.terminationStatus,
      output: collected.data,
      isTimedOut: reason == .timedOut)
  }

  fileprivate static func end(_ process: Process, _ watch: ProcessWatch) {
    process.terminate()
    if watch.waitForExit(seconds: 2) { return }
    #if !os(Windows)
      kill(process.processIdentifier, SIGKILL)
    #endif
    watch.waitForExit()
  }
}

/// 動いている `Feeder`。
private struct RunningFeeder {
  private let process = Process()
  private let watch = ProcessWatch(timeout: .infinity, silenceTimeout: nil)

  init(
    _ feeder: Feeder, output: Pipe, environment: [String: String], directory: URL
  ) throws {
    process.executableURL = feeder.executable
    process.arguments = feeder.arguments
    process.environment = environment
    process.currentDirectoryURL = directory
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    process.terminationHandler = { [watch] _ in watch.exit() }
    try process.run()
  }

  @discardableResult
  func stop(waiting seconds: TimeInterval = 0) -> Int32 {
    if !watch.waitForExit(seconds: seconds) { ProcessRunner.end(process, watch) }
    return process.terminationStatus
  }
}

/// 動かしたプログラムを、いつ終わらせるかを決める。
private final class ProcessWatch: @unchecked Sendable {
  enum Reason { case exited, timedOut, cancelled }

  private let deadline: Date
  private let silenceTimeout: TimeInterval?
  // 下の変数には必ずconditionを通して触れる
  private let condition = NSCondition()
  private var heardAt = Date()
  private var isExited = false
  private var isCancelled = false

  /// - Parameter silenceTimeout: 出力がこれだけ途切れたら、時間切れとみなす。
  init(timeout: TimeInterval, silenceTimeout: TimeInterval?) {
    deadline = timeout.isInfinite ? .distantFuture : Date().addingTimeInterval(timeout)
    self.silenceTimeout = silenceTimeout
  }

  func hear() { condition.withLock { heardAt = Date() } }

  func exit() { change { isExited = true } }

  func cancel() { change { isCancelled = true } }

  private func change(_ body: () -> Void) {
    condition.withLock {
      body()
      condition.broadcast()
    }
  }

  func wait() -> Reason {
    condition.withLock {
      while true {
        if isExited { return .exited }
        if isCancelled { return .cancelled }
        let limit = silenceTimeout.map { min(deadline, heardAt.addingTimeInterval($0)) } ?? deadline
        if limit <= Date() { return .timedOut }
        _ = condition.wait(until: limit)
      }
    }
  }

  @discardableResult
  func waitForExit(seconds: TimeInterval = .infinity) -> Bool {
    let limit = seconds.isInfinite ? Date.distantFuture : Date().addingTimeInterval(seconds)
    return condition.withLock {
      while !isExited, limit > Date() { _ = condition.wait(until: limit) }
      return isExited
    }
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
    let urls = candidates.map {
      $0.hasPrefix("~/")
        ? home.appendingPathComponent(String($0.dropFirst(2))) : URL(fileURLWithPath: $0)
    }
    return (urls + searchPath(for: urls.map(\.lastPathComponent)))
      .first { FileManager.default.isExecutableFile(atPath: $0.path) }
  }

  #if os(Windows)
    static let claudeCandidates = ["~/.local/bin/claude.exe"]
    static let ffmpegCandidates = ["~/AppData/Local/Microsoft/WinGet/Links/ffmpeg.exe"]
    static let ytDlpCandidates = ["~/AppData/Local/Microsoft/WinGet/Links/yt-dlp.exe"]
    static let tailscaleCandidates = ["C:/Program Files/Tailscale/tailscale.exe"]

    /// Windowsでは、どこから起動しても利用者のPATHが渡る。導入の方法で場所が変わるので、ここも探す。
    private static func searchPath(for names: [String]) -> [URL] {
      let path = ProcessInfo.processInfo.environment.first { $0.key.uppercased() == "PATH" }
      return (path?.value ?? "").split(separator: ";").flatMap { folder in
        Set(names).map { URL(fileURLWithPath: String(folder)).appendingPathComponent($0) }
      }
    }
  #else
    static let claudeCandidates = [
      "~/.local/bin/claude", "~/.claude/local/claude", "/opt/homebrew/bin/claude",
      "/usr/local/bin/claude",
    ]

    static let ffmpegCandidates = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"]

    static let ytDlpCandidates = [
      "/opt/homebrew/bin/yt-dlp", "/usr/local/bin/yt-dlp", "~/.local/bin/yt-dlp",
    ]

    static let tailscaleCandidates = [
      "/Applications/Tailscale.app/Contents/MacOS/Tailscale", "/opt/homebrew/bin/tailscale",
      "/usr/local/bin/tailscale",
    ]

    private static func searchPath(for names: [String]) -> [URL] { [] }
  #endif

  /// 呼び出し先に渡す環境。
  ///
  /// Claude Codeの設定はすべて外す。残っていると、課金の先や接続先が変わったり、
  /// 渡したAPIキーが黙って無視されたりする。
  static func environment(
    from base: [String: String] = ProcessInfo.processInfo.environment
  ) -> [String: String] {
    // Windowsでは、変数の名前の大文字と小文字が区別されない
    var environment = base.filter { variable in
      !["ANTHROPIC", "CLAUDE"].contains { variable.key.uppercased().hasPrefix($0) }
    }
    // Finderから開いたアプリにはターミナルの変数が無い。Tailscaleは、これが無いと
    // コマンドではなくアプリとして動こうとして失敗する
    environment["TAILSCALE_BE_CLI"] = "1"
    #if !os(Windows)
      let paths = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
      let current = (base["PATH"] ?? "").split(separator: ":").map(String.init)
      environment["PATH"] = (current + paths.filter { !current.contains($0) })
        .joined(separator: ":")
    #endif
    return environment
  }
}
