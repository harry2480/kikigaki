import Domain
import Foundation

/// YouTubeのライブ配信の音を、マイクと同じ形で渡す。ほかの録音元は、そのまま `base` に任せる。
public final class BroadcastCapture: AudioCapture, @unchecked Sendable {
  private struct Running {
    let task: Task<Void, Never>
    let output: AsyncStream<CaptureEvent>.Continuation
  }

  private let base: any AudioCapture
  private let youTube: YouTube
  private let retrySeconds: Double
  // runningには必ずlockを通して触れる
  private let lock = NSLock()
  private var running: Running?

  public convenience init(base: any AudioCapture) { self.init(base: base, youTube: YouTube()) }

  init(base: any AudioCapture, youTube: YouTube, retrySeconds: Double = 10) {
    self.base = base
    self.youTube = youTube
    self.retrySeconds = retrySeconds
  }

  public func sources() -> [AudioSource] { base.sources() }

  public func start(source: AudioSource) async throws -> AsyncStream<CaptureEvent> {
    guard source.kind == .broadcast else { return try await base.start(source: source) }
    guard let link = VideoLink(id: source.id), let ffmpeg = youTube.findPrograms().ffmpeg else {
      throw CaptureError.sourceNotFound
    }
    let (stream, output) = AsyncStream<CaptureEvent>.makeStream(bufferingPolicy: .unbounded)
    // つながるまでの間も、待っていることを画面に出す
    output.yield(.unavailable)
    let task = Task.detached { [youTube, retrySeconds] in
      await Self.follow(link, youTube, ffmpeg, retrySeconds, output)
      output.finish()
    }
    lock.withLock { running = .init(task: task, output: output) }
    return stream
  }

  public func stop() async {
    let current = lock.withLock {
      defer { running = nil }
      return running
    }
    guard let current else { return await base.stop() }
    // 場所を調べている途中でも、停止を待たせない
    current.task.cancel()
    current.output.finish()
  }

  /// 配信が終わるまで、切れてもつなぎ直す。
  private static func follow(
    _ link: VideoLink, _ youTube: YouTube, _ ffmpeg: URL, _ retrySeconds: Double,
    _ output: AsyncStream<CaptureEvent>.Continuation
  ) async {
    var finishedCount = 0
    while !Task.isCancelled {
      let listing = try? await youTube.look(link)
      if let sound = listing?.sound {
        finishedCount = 0
        let exitCode = await listen(sound, ffmpeg, output)
        output.yield(.unavailable)
        // 途中で切れたなら、すぐにつなぎ直す。終わりまで読んだのなら、配信の状態が
        // 変わるのを待つ。すぐにつなぐと、終わった配信の古い音をもう一度録ってしまう
        if exitCode != 0 {
          try? await Task.sleep(for: .seconds(retrySeconds / 10))
          continue
        }
        try? await Task.sleep(for: .seconds(retrySeconds))
      } else if listing?.video.state == .finished {
        finishedCount += 1
        // 一時的な誤りで録音を終えないよう、続けて2回確かめる
        if finishedCount == 2 {
          output.yield(.ended)
          return
        }
      }
      try? await Task.sleep(for: .seconds(retrySeconds))
    }
  }

  static func arguments(for sound: URL) -> [String] {
    [
      // 一覧の中に別の場所が書かれていても、手元のファイルは読ませない
      "-nostdin", "-v", "error", "-rw_timeout", "15000000",
      "-protocol_whitelist", "https,tls,tcp,crypto", "-i", sound.absoluteString,
      "-map", "0:a:0", "-ac", "1", "-ar", String(AudioPosition.sampleRate),
      "-flush_packets", "1", "-f", "s16le", "-protocol_whitelist", "pipe", "pipe:1",
    ]
  }

  /// 切れるまで音を渡す。返すのは、終わりまで読めば0、途中で切れればほかの数。
  private static func listen(
    _ sound: URL, _ ffmpeg: URL, _ output: AsyncStream<CaptureEvent>.Continuation
  ) async -> Int32 {
    let samples = SampleReader { output.yield(.samples($0)) }
    let result = try? await ProcessRunner.run(
      ffmpeg, arguments: arguments(for: sound), environment: ExecutableFinder.environment(),
      directory: FileManager.default.temporaryDirectory, timeout: 24 * 3_600,
      silenceTimeout: 30, keepsOutput: false, onOutput: { samples.append($0) })
    return result?.exitCode ?? -1
  }
}

/// 途中で切れて届くバイトを、16ビットの音にする。
private final class SampleReader: @unchecked Sendable {
  private let receive: @Sendable ([Int16]) -> Void
  // 下の変数には必ずlockを通して触れる
  private let lock = NSLock()
  private var rest = Data()

  init(_ receive: @escaping @Sendable ([Int16]) -> Void) { self.receive = receive }

  func append(_ data: Data) {
    let samples: [Int16] = lock.withLock {
      rest.append(data)
      let count = rest.count / 2
      defer { rest = Data(rest.dropFirst(count * 2)) }
      return rest.withUnsafeBytes { raw in
        (0..<count).map {
          Int16(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self))
        }
      }
    }
    if !samples.isEmpty { receive(samples) }
  }
}
