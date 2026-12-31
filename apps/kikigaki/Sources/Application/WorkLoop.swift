import Foundation

/// 裏の処理の合図。新しい仕事が入ったときと、一定の間隔で処理を起こす。
struct WorkLoop: Sendable {
  private let signals: AsyncStream<Void>
  private let signal: AsyncStream<Void>.Continuation

  init() {
    (signals, signal) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
  }

  /// 待たずに戻る。続けて呼んでも1回にまとまる。
  func wake() {
    signal.yield()
  }

  /// 今の仕事が終わったら `run` を終わらせる。
  func finish() {
    signal.finish()
  }

  /// 取り消されるか `finish` を呼ばれるまで `work` を繰り返す。やり直しの時刻が来たことに気付けるよう、5秒ごとにも呼ぶ。
  func run(
    isolation: isolated (any Actor)? = #isolation, _ work: () async -> Void
  ) async {
    let timer = Task { [signal] in
      while (try? await Task.sleep(for: .seconds(5))) != nil { signal.yield() }
    }
    defer { timer.cancel() }
    await work()
    for await _ in signals {
      await work()
    }
  }
}
