import Domain
import Foundation

/// 録音の前に、選んだ所から音が入っているかを確かめる。音は保存しない。
///
/// 点検の画面が開いている間だけ動かす。`check` がしばらく呼ばれなければ自分で止まる。
public actor SourceMonitor {
  private let capture: any AudioCapture
  private let idleSeconds: Double
  private var source: AudioSource?
  private var consumer: Task<Void, Never>?
  private var idleTimer: Task<Void, Never>?
  private var level = SoundLevel.floor
  /// 開始と停止は待ちを挟むため、1つずつ順番に行う。
  private var generation = 0

  public init(capture: any AudioCapture, idleSeconds: Double = 10) {
    self.capture = capture
    self.idleSeconds = idleSeconds
  }

  /// 今の音量(dBFS)。まだ動いていなければ取り込みを始める。
  public func check(_ source: AudioSource) async throws -> Double {
    if self.source != source {
      await stop()
      self.source = source
      let current = generation
      do {
        let stream = try await capture.start(source: source)
        // 待っている間に止められていたら、取り込みを残さない
        guard current == generation else {
          await capture.stop()
          return SoundLevel.floor
        }
        consumer = Task { [weak self] in
          for await event in stream {
            switch event {
            case .samples(let samples): await self?.update(SoundLevel.decibels(samples))
            case .unavailable: await self?.update(SoundLevel.floor)
            case .switched, .ended: break
            }
          }
        }
      } catch {
        self.source = nil
        throw error
      }
    }
    restartIdleTimer()
    return level
  }

  public func stop() async {
    generation += 1
    idleTimer?.cancel()
    idleTimer = nil
    level = SoundLevel.floor
    guard source != nil else { return }
    source = nil
    await capture.stop()
    consumer?.cancel()
    consumer = nil
  }

  private func update(_ level: Double) {
    self.level = level
  }

  private func restartIdleTimer() {
    idleTimer?.cancel()
    idleTimer = Task { [weak self, idleSeconds] in
      guard (try? await Task.sleep(for: .seconds(idleSeconds))) != nil else { return }
      await self?.stop()
    }
  }
}
