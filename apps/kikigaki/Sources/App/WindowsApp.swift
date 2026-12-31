#if os(Windows)
  import Application
  import CWindows
  import Domain
  import Foundation
  import Web

  /// 通知領域だけに出るアプリ。専用の窓は作らない。画面はブラウザで開く。
  @main
  enum KikigakiApp {
    /// 窓の無い状態で起動し直した後に付く印。
    private static let hiddenArgument = "--run"

    static func main() {
      guard CommandLine.arguments.contains(hiddenArgument) else {
        if !kk_relaunch_hidden(hiddenArgument) { kk_show_error("Kikigakiを起動できません") }
        return
      }
      let service: KikigakiService
      do {
        service = KikigakiService(try makeDependencies())
      } catch {
        kk_show_error("保存先を開けません")
        return
      }
      // このスレッドは通知領域が使うので、MainActorでは何も動かさない
      Task.detached { await service.launch() }
      Task.detached { await watch(service) }
      Task.detached {
        do {
          try await WebServer(service: service).run()
        } catch {
          currentState.fail("画面を開けません")
          kk_show_error(
            "\(WebServer.defaultPort)番を使えないため、画面を開けません。"
              + "Kikigakiがすでに起動していないか、通知領域を確かめてください")
        }
      }
      kk_run_tray("http://127.0.0.1:\(WebServer.defaultPort)") { text, capacity in
        currentState.copy(to: text, capacity: Int(capacity))
      }

      // 録音を止め、記録を書き終えてから終わる
      let finished = DispatchSemaphore(value: 0)
      Task.detached {
        await service.shutdown()
        finished.signal()
      }
      finished.wait()
      exit(0)
    }

    private static func watch(_ service: KikigakiService) async {
      while !Task.isCancelled {
        let state = await service.recordingState()
        currentState.set(state.label, isActive: state != .stopped)
        try? await Task.sleep(for: .milliseconds(500))
      }
    }
  }

  /// 通知領域に出す状態。Cからの呼び出しで読むため、全体で1つだけ持つ。
  private let currentState = DisplayedState()

  private final class DisplayedState: @unchecked Sendable {
    // 変わる値には必ずlockを通して触れる
    private let lock = NSLock()
    private var label = RecordingState.stopped.label
    private var isActive = false
    /// 録音を使えない理由。
    private var problem: String?

    func fail(_ problem: String) { lock.withLock { self.problem = problem } }

    func set(_ label: String, isActive: Bool) {
      lock.withLock {
        self.label = label
        self.isActive = isActive
      }
    }

    func copy(to text: UnsafeMutablePointer<CChar>?, capacity: Int) -> Bool {
      let (label, isActive) = lock.withLock { (problem ?? self.label, self.isActive) }
      if let text { label.withCString { _ = strcpy_s(text, capacity, $0) } }
      return isActive
    }
  }
#endif
