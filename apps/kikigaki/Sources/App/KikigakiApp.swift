#if os(macOS)
  import AppKit
  import Domain
  import SwiftUI

  /// メニューバーだけに出るアプリ。専用の窓は作らない。
  @main
  struct KikigakiApp: App {
    @State private var recording = RecordingState.stopped

    var body: some Scene {
      MenuBarExtra("Kikigaki \(recording.label)", systemImage: recording.symbolName) {
        Text(recording.label)
        Divider()
        Button("Kikigakiを終了") { NSApplication.shared.terminate(nil) }
          .keyboardShortcut("q")
      }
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
#else
  /// macOS以外では、層のビルドとテストだけを確かめる。
  @main
  enum KikigakiApp {
    static func main() {
      print("KikigakiはmacOS専用です")
    }
  }
#endif
