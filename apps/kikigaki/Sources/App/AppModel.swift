#if os(macOS)
  import Application
  import Domain
  import Foundation
  import Infrastructure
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
        let service = KikigakiService(try Self.makeDependencies())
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

    private static func makeDependencies() throws -> KikigakiService.Dependencies {
      let folder = try KikigakiFolder()
      let database = try AppDatabase(path: folder.database.path)
      let speechModel = folder.speechModel.path
      let audio = try WAVFileStore(directory: folder.audio)
      let claude = CreditFirstClaude()
      return .init(
        capture: MacCapture(), monitorCapture: MacCapture(),
        audio: audio, importer: audio,
        sleepPreventer: ActivitySleepPreventer(),
        makeDetector: { try SileroSpeechDetector(modelPath: speechModel) },
        transcriber: CohereTranscriber(modelPath: folder.transcriptionModel.path),
        diarizer: FluidSpeakerDiarizer(model: folder.speakerModel),
        languageModel: claude, network: PathNetworkStatus(),
        device: MacStatus(folder: folder.root),
        external: CommandLineServices(port: WebServer.defaultPort, claude: claude),
        owner: FileOwnerStore(folder: folder),
        noteStore: MarkdownNoteStore(directory: folder.notes),
        log: FileActivityLog(directory: folder.logs),
        sessions: database.sessions, talks: database.talks, segments: database.segments,
        pauses: database.pauses, speakers: database.speakers,
        doubts: database.doubts, terms: database.terms,
        notes: database.notes,
        translations: database.translations, digests: database.digests,
        questions: database.questions, photos: database.photos,
        photoStore: FilePhotoStore(directory: folder.photos),
        discarder: TrashDiscarder(folder: folder),
        interruptedWork: database.interruptedWork)
    }
  }
#endif
