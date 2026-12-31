#if os(macOS)
  import Application
  import Domain
  import Observation
  import Web

  /// 部品を組み立てて動かし、メニューバーに出す状態を持つ。
  @MainActor
  @Observable
  final class AppModel {
    private(set) var recording = RecordingState.stopped
    /// 録音を使えない理由。
    private(set) var problem: String?

    private var service: KikigakiService?

    func launch() {
      do {
        let service = KikigakiService(try makeDependencies())
        self.service = service
        Task {
          await service.launch()
          Task { await watch(service) }
          do {
            try await WebServer(service: service).run()
          } catch {
            problem = "\(WebServer.defaultPort)番を使えないため、画面を開けません"
          }
        }
      } catch {
        problem = "保存先を開けません"
      }
    }

    func shutdown() async {
      await service?.shutdown()
    }

    private func watch(_ service: KikigakiService) async {
      while !Task.isCancelled {
        let latest = await service.recordingState()
        if latest != recording { recording = latest }
        try? await Task.sleep(for: .milliseconds(500))
      }
    }
  }
#endif
