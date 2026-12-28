import Domain
import Foundation

/// 録音の前に、マイクに音が入っているかを確かめる。音は保存しない。
///
/// 点検の画面が開いている間だけ動かす。`check` がしばらく呼ばれなければ自分で止まる。
public actor MicrophoneMonitor {
  private let capture: any AudioCapture
  private let idleSeconds: Double
  private var microphone: Microphone?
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
  public func check(_ microphone: Microphone) async throws -> Double {
    if self.microphone != microphone {
      await stop()
      self.microphone = microphone
      let current = generation
      do {
        let stream = try await capture.start(microphone: microphone)
        // 待っている間に止められていたら、取り込みを残さない
        guard current == generation else {
          await capture.stop()
          return SoundLevel.floor
        }
        consumer = Task { [weak self] in
          for await event in stream {
            guard case .samples(let samples) = event else { continue }
            await self?.update(SoundLevel.decibels(samples))
          }
        }
      } catch {
        self.microphone = nil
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
    guard microphone != nil else { return }
    microphone = nil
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
