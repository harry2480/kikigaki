#if os(macOS) || os(Windows)
  import Application
  import Foundation
  import Infrastructure
  import Web

  /// OSに合わせて、部品を組み立てる。
  func makeDependencies() throws -> KikigakiService.Dependencies {
    let folder = try KikigakiFolder()
    let database = try AppDatabase(path: folder.database.path)
    let speechModel = folder.speechModel.path
    let audio = try WAVFileStore(directory: folder.audio)
    let claude = CreditFirstClaude()
    #if os(Windows)
      let (capture, monitorCapture) = (WindowsCapture(), WindowsCapture())
      let sleepPreventer = WindowsSleepPreventer()
      let network = WindowsNetworkStatus()
      let device = WindowsStatus(folder: folder.root)
      let diarizer = NemotronSpeakerDiarizer(modelPath: folder.speakerModel.path)
    #else
      let (capture, monitorCapture) = (MacCapture(), MacCapture())
      let sleepPreventer = ActivitySleepPreventer()
      let network = PathNetworkStatus()
      let device = MacStatus(folder: folder.root)
      let diarizer = FluidSpeakerDiarizer(model: folder.speakerModel)
    #endif
    return .init(
      capture: BroadcastCapture(base: capture), monitorCapture: monitorCapture,
      audio: audio, importer: audio, videoSite: YouTube(folder: folder.videos),
      sleepPreventer: sleepPreventer,
      makeDetector: { try SileroSpeechDetector(modelPath: speechModel) },
      transcriber: CohereTranscriber(modelPath: folder.transcriptionModel.path),
      diarizer: diarizer,
      languageModel: claude, network: network,
      device: device,
      external: CommandLineServices(port: WebServer.defaultPort, claude: claude),
      owner: FileOwnerStore(folder: folder),
      noteStore: MarkdownNoteStore(directory: folder.notes),
      log: FileActivityLog(directory: folder.logs),
      sessions: database.sessions, talks: database.talks, segments: database.segments,
      pauses: database.pauses, speakers: database.speakers,
      doubts: database.doubts, divisions: database.divisions, terms: database.terms,
      imports: database.imports, notes: database.notes,
      translations: database.translations, digests: database.digests,
      questions: database.questions, photos: database.photos,
      photoStore: FilePhotoStore(directory: folder.photos),
      discarder: TrashDiscarder(folder: folder),
      interruptedWork: database.interruptedWork)
  }
#endif
