#if os(macOS)
  import AppKit
  import Domain
  import SwiftUI

  /// メニューバーだけに出るアプリ。専用の窓は作らない。画面はブラウザで開く。
  @main
  struct KikigakiApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
      MenuBarExtra {
        Text(delegate.model.problem ?? delegate.model.recording.label)
        Divider()
        Button("Kikigakiを終了") { NSApplication.shared.terminate(nil) }
          .keyboardShortcut("q")
      } label: {
        Label(
          "Kikigaki \(delegate.model.problem ?? delegate.model.recording.label)",
          systemImage: delegate.model.problem == nil
            ? delegate.model.recording.symbolName : "exclamationmark.triangle")
      }
    }
  }

  @MainActor
  final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
      model.launch()
    }

    /// 録音を止め、記録を書き終えてから終わる。
    func applicationShouldTerminate(
      _ sender: NSApplication
    ) -> NSApplication.TerminateReply {
      if model.recording != .stopped, !confirmStop() { return .terminateCancel }
      Task {
        await model.shutdown()
        sender.reply(toApplicationShouldTerminate: true)
      }
      return .terminateLater
    }

    private func confirmStop() -> Bool {
      let alert = NSAlert()
      alert.messageText = "録音を止めて終了しますか"
      alert.informativeText = "\(model.recording.label)です。ここまでの音声は保存されます。"
      alert.addButton(withTitle: "録音を続ける")
      alert.addButton(withTitle: "止めて終了")
      NSApplication.shared.activate(ignoringOtherApps: true)
      return alert.runModal() == .alertSecondButtonReturn
    }
  }

  extension RecordingState {
    fileprivate var symbolName: String {
      switch self {
      case .stopped: "mic.slash"
      case .recording: "record.circle.fill"
      case .paused: "pause.circle"
      }
    }
  }
#elseif !os(Windows)
  /// ほかのOSでは、層のビルドとテストだけを確かめる。
  @main
  enum KikigakiApp {
    static func main() {
      print("KikigakiはmacOSとWindowsで動きます")
    }
  }
#endif
