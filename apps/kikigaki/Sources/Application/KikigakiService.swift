import Domain
import Foundation

public enum ServiceError: Error, Equatable {
  case notEnoughSpace
  case sourceNotFound
  case invalid(String)
  case tailscaleUserUnknown
  /// 録音中か、ほかの準備の途中。
  case busy(String)
}

/// 録音中の画面に出す警告。
public struct ServiceWarning: Equatable, Sendable {
  public let id: String
  public let message: String
}

/// 録音しながら変わり続ける状態。
public struct LiveState: Equatable, Sendable {
  public let recorder: RecorderSnapshot
  /// 録音中の講演。記録ができるまでの短い間はnil。
  public let talkID: Talk.ID?
  /// 話している途中の、書きかけの文。
  public let draft: TranscriptDraft?
  public let warnings: [ServiceWarning]
  public let unfinishedSegments: Int
  public let unfinishedTranslations: Int
  public let unfinishedNotes: Int
  /// 途中の処理の進み具合。数えられるものだけ。
  public let works: [WorkProgress]
  /// 処理が終わるまでの、およその時間。見積もれるものだけ。
  public let remaining: [RemainingWork]
  /// 画面が待っている、ファイルの取り込みや文字起こしのし直しの準備。していなければnil。
  public let preparation: PreparationProgress?
  /// 裏で進めている取り込みと、その結果。始めた順。
  public let imports: [BackgroundImport]
  /// 録音だけを続け、ほかの処理を後回しにしている。
  public let isSuspended: Bool
}

/// 音声を、文字起こしできる形に整えている間の進み具合。
public struct PreparationProgress: Equatable, Sendable {
  public enum Step: String, Sendable, Codable {
    /// ほかの動画を受け取り終えるのを待っている。
    case queued
    /// インターネットにつながるのを待っている。
    case waiting
    /// YouTubeから音を受け取っている。
    case downloading
    /// 受け取り終え、ほかの音声の準備が終わるのを待っている。
    case received
    /// 録音と同じ形の音に変えている。
    case converting
    /// 話している所を探して、区切っている。
    case cutting
  }

  public let step: Step
  /// 0から1。長さが分からない形式ではnil。
  public let fraction: Double?
}

public struct TalkDetail: Sendable {
  public let talk: Talk
  public let segments: [Segment]
  public let translations: [Segment.ID: Translation]
  public let pauses: [Pause]
  public let speakers: [Speaker]
  public let doubts: [Segment.ID: [Doubt]]
  public let photos: [Photo]
  public let note: String?
  /// 複数の講演に分ける候補。分けた後は、分けた範囲。
  public let divisionParts: [DivisionPart]
  /// この講演を分けてできた講演。
  public let divided: [Talk]
  /// この講演が分けてできたものなら、分ける前の録音。消してあれば空。
  public let origin: Talk?
  /// 同じ録音を分けてできた講演。この講演も含み、始まりの順に並ぶ。
  public let siblings: [Talk]
  /// YouTubeの元の動画。分けた講演なら、その始まりの所。
  public let videoURL: String?
}

/// 画面に送る変化の中身。
public struct ServiceUpdates: Sendable {
  public let cursor: String
  public var segments: [Segment] = []
  /// 前の文につながれて、無くなった文。
  public var removedSegments: [Segment.ID] = []
  public var translations: [Segment.ID: Translation] = [:]
  public var doubts: [Segment.ID: [Doubt]] = [:]
  public var talks: [Talk] = []
  public var removedTalks: [Talk.ID] = []
  public var pauses: [Session.ID: [Pause]] = [:]
  public var speakers: [Talk.ID: [Speaker]] = [:]
  public var photos: [Session.ID: [Photo]] = [:]
  /// 質問か答えが変わった講演。
  public var questionTalks: [Talk.ID] = []
  public var hasDigests = false
}

/// 録音と裏の処理を組み立て、画面とメニューバーからの操作を受ける。
public actor KikigakiService {
  public struct Dependencies: Sendable {
    public var capture: any AudioCapture
    /// 点検で音量を見るための取り込み。録音用とは別にする。
    public var monitorCapture: any AudioCapture
    public var audio: any AudioFileStore
    public var importer: any AudioImporter
    public var videoSite: any VideoSite
    public var sleepPreventer: any SleepPreventer
    public var makeDetector: @Sendable () async throws -> any SpeechDetector
    public var transcriber: any Transcriber
    public var diarizer: any SpeakerDiarizer
    public var languageModel: any LanguageModel
    public var network: any NetworkStatus
    public var device: any DeviceStatus
    public var external: any ExternalServices
    public var owner: any OwnerStore
    public var noteStore: any NoteStore
    public var log: any ActivityLog
    public var sessions: any SessionRepository
    public var talks: any TalkRepository
    public var segments: any SegmentRepository
    public var pauses: any PauseRepository
    public var speakers: any SpeakerRepository
    public var doubts: any DoubtRepository
    public var divisions: any DivisionRepository
    public var terms: any TermRepository
    public var imports: any ImportRepository
    public var notes: any NoteRepository
    public var translations: any TranslationRepository
    public var digests: any DigestRepository
    public var questions: any QuestionRepository
    public var photos: any PhotoRepository
    public var photoStore: any PhotoStore
    public var discarder: any FileDiscarder
    public var interruptedWork: any InterruptedWorkRepository
    public var now: @Sendable () -> Date

    public init(
      capture: any AudioCapture, monitorCapture: any AudioCapture, audio: any AudioFileStore,
      importer: any AudioImporter, videoSite: any VideoSite,
      sleepPreventer: any SleepPreventer,
      makeDetector: @escaping @Sendable () async throws -> any SpeechDetector,
      transcriber: any Transcriber, diarizer: any SpeakerDiarizer,
      languageModel: any LanguageModel,
      network: any NetworkStatus, device: any DeviceStatus, external: any ExternalServices,
      owner: any OwnerStore, noteStore: any NoteStore, log: any ActivityLog,
      sessions: any SessionRepository, talks: any TalkRepository,
      segments: any SegmentRepository, pauses: any PauseRepository,
      speakers: any SpeakerRepository, doubts: any DoubtRepository,
      divisions: any DivisionRepository, terms: any TermRepository,
      imports: any ImportRepository, notes: any NoteRepository,
      translations: any TranslationRepository, digests: any DigestRepository,
      questions: any QuestionRepository, photos: any PhotoRepository,
      photoStore: any PhotoStore, discarder: any FileDiscarder,
      interruptedWork: any InterruptedWorkRepository,
      now: @escaping @Sendable () -> Date = { Date() }
    ) {
      self.capture = capture
      self.monitorCapture = monitorCapture
      self.audio = audio
      self.importer = importer
      self.videoSite = videoSite
      self.sleepPreventer = sleepPreventer
      self.makeDetector = makeDetector
      self.transcriber = transcriber
      self.diarizer = diarizer
      self.languageModel = languageModel
      self.network = network
      self.device = device
      self.external = external
      self.owner = owner
      self.noteStore = noteStore
      self.log = log
      self.sessions = sessions
      self.talks = talks
      self.segments = segments
      self.pauses = pauses
      self.speakers = speakers
      self.doubts = doubts
      self.divisions = divisions
      self.terms = terms
      self.imports = imports
      self.notes = notes
      self.translations = translations
      self.digests = digests
      self.questions = questions
      self.photos = photos
      self.photoStore = photoStore
      self.discarder = discarder
      self.interruptedWork = interruptedWork
      self.now = now
    }
  }

  /// 録音中に音がこれだけ届かなければ警告する(秒)。静かな場所でも、動いていれば音は届く。
  static let noSoundSeconds = 5.0

  let parts: Dependencies
  let board = ActivityBoard()
  private let clock: WorkClock
  let recorder: Recorder
  private let ledger: RecordLedger
  private let pipeline: SegmentPipeline
  private let monitor: SourceMonitor
  private let gate: LanguageModelGate
  let transcription: TranscriptionWorker
  private let draft: DraftWorker
  private let speaker: SpeakerWorker
  let translation: TranslationWorker
  private let note: NoteWorker
  private let doubt: DoubtWorker
  let division: DivisionWorker
  private let digest: DigestWorker
  let question: QuestionWorker
  private let preflight: Preflight

  /// 音声の形を変えるか、区切っている。機械に重いので、1つずつ行う。
  var isPreparing = false
  /// 画面が待っている取り込みがある。
  var isImporting = false
  /// 画面が待っている取り込みをやめさせる。
  var stopImport: (@Sendable () -> Void)?
  /// 裏で進めている取り込み。
  var backgroundImports: [PendingImport.ID: Task<Void, Never>] = [:]
  /// 取り込んでいる動画。
  var activeVideos: Set<VideoLink> = []
  /// まだ受け取り終えていない動画。始めた順。
  var receiving: [PendingImport.ID] = []
  /// アプリを終えている。止まった取り込みは、次の起動で続きから進める。
  var isEnding = false
  /// 動画を受け取るプログラムを更新している。
  var isUpdatingVideoTool = false
  var videoToolProblem: String?

  private var tasks: [Task<Void, Never>] = []
  private var transcriptionTask: Task<Void, Never>?
  private var draftTask: Task<Void, Never>?
  private var isSuspended = false
  private var deviceWarnings: [ServiceWarning] = []
  private var deviceCheckedAt = Date.distantPast

  public init(_ parts: Dependencies) {
    self.parts = parts
    let board = board
    let clock = WorkClock()
    self.clock = clock
    gate = LanguageModelGate(base: parts.languageModel, network: parts.network, now: parts.now)
    let translation = TranslationWorker(
      translations: parts.translations, talks: parts.talks, terms: parts.terms, gate: gate,
      log: parts.log, now: parts.now
    ) { ids, _ in
      // 録音中は発言を待つ時間が入り、速さが分からない
      if board.currentTalkID == nil { clock.count(.translation, ids.count, at: parts.now()) }
      for id in ids { board.add(.segment(id)) }
    }
    let note = NoteWorker(
      notes: parts.notes, talks: parts.talks, segments: parts.segments,
      speakers: parts.speakers, terms: parts.terms, store: parts.noteStore, gate: gate,
      log: parts.log, now: parts.now, clock: clock
    ) { board.add(.talk($0)) }
    let doubt = DoubtWorker(
      doubts: parts.doubts, segments: parts.segments, terms: parts.terms, gate: gate,
      log: parts.log, now: parts.now, clock: clock
    ) { talkID, segmentIDs in
      board.add(.talk(talkID))
      for id in segmentIDs { board.add(.segment(id)) }
      // 自動で直した文を訳し直し、待たせていたノートに進む
      if !segmentIDs.isEmpty { translation.wake() }
      note.wake()
    }
    let division = DivisionWorker(
      divisions: parts.divisions, segments: parts.segments, gate: gate, log: parts.log,
      now: parts.now, clock: clock
    ) {
      board.add(.talk($0))
      // 分けないと決まった講演は、止めていた処理に進む
      doubt.wake()
      note.wake()
    }
    let speaker = SpeakerWorker(
      speakers: parts.speakers, segments: parts.segments, sessions: parts.sessions,
      store: parts.audio, diarizer: parts.diarizer, log: parts.log, now: parts.now, clock: clock
    ) {
      board.add(.talk($0))
      division.wake()
      note.wake()
    }
    let transcription = TranscriptionWorker(
      segments: parts.segments, talks: parts.talks, sessions: parts.sessions,
      store: parts.audio, transcriber: parts.transcriber, now: parts.now
    ) { change in
      switch change {
      case .transcribed(let id, _):
        if board.currentTalkID == nil { clock.count(.transcription, 1, at: parts.now()) }
        board.add(.segment(id))
        translation.wake()
        speaker.wake()
        division.wake()
        doubt.wake()
        note.wake()
      case .failed(let id, _):
        board.add(.segment(id))
        speaker.wake()
        division.wake()
        doubt.wake()
        note.wake()
        parts.log.record("文字起こしに失敗: 区間\(id)")
      case .unavailable(let isUnavailable):
        board.isTranscriptionUnavailable = isUnavailable
        parts.log.record(isUnavailable ? "文字起こしの部品が動かない" : "文字起こしの部品が戻った")
      }
    }
    digest = DigestWorker(
      digests: parts.digests, talks: parts.talks, terms: parts.terms, store: parts.noteStore,
      gate: gate, log: parts.log, now: parts.now
    ) { board.add(.digests) }
    question = QuestionWorker(
      questions: parts.questions, segments: parts.segments, speakers: parts.speakers,
      terms: parts.terms, gate: gate, log: parts.log, now: parts.now,
      onDraft: { board.answer = $0 }, onChange: { board.add(.questions($0)) })
    ledger = RecordLedger(
      repositories: .init(
        sessions: parts.sessions, talks: parts.talks, segments: parts.segments,
        pauses: parts.pauses),
      onChange: { change in
        switch change {
        case .talkStarted(let id):
          board.currentTalkID = id
          board.add(.talk(id))
        case .segmentAdded(let segment):
          board.add(.segment(segment.id))
          transcription.wake()
        case .paused:
          if let id = board.currentTalkID { board.add(.talk(id)) }
        case .talkEnded(let id):
          board.add(.talk(id))
          speaker.wake()
          doubt.wake()
          note.wake()
          translation.wake()
        case .sessionEnded:
          board.currentTalkID = nil
        case .failing(let isFailing):
          board.isDatabaseFailing = isFailing
          parts.log.record(isFailing ? "記録をDBに書けない" : "記録をDBに書けるように戻った")
        }
      })
    self.speaker = speaker
    self.translation = translation
    self.note = note
    self.doubt = doubt
    self.division = division
    self.transcription = transcription
    pipeline = SegmentPipeline(ledger: ledger, makeDetector: parts.makeDetector)
    draft = DraftWorker(
      pipeline: pipeline, transcription: transcription, transcriber: parts.transcriber,
      talks: parts.talks, currentTalkID: { board.currentTalkID },
      onDraft: { board.draft = $0 })
    recorder = Recorder(
      capture: parts.capture, store: parts.audio, sleepPreventer: parts.sleepPreventer,
      now: parts.now)
    monitor = SourceMonitor(capture: parts.monitorCapture)
    preflight = Preflight(device: parts.device, external: parts.external, now: parts.now)
  }

  // MARK: 起動と終了

  /// 途中で落ちた録音を直してから、裏の処理を始める。録音の操作を受ける前に1回だけ呼ぶ。
  public func launch() async {
    guard tasks.isEmpty else { return }
    let recovery = RecordingRecovery(
      store: parts.audio,
      repositories: .init(
        sessions: parts.sessions, talks: parts.talks, segments: parts.segments,
        pauses: parts.pauses),
      interruptedWork: parts.interruptedWork, makeDetector: parts.makeDetector)
    let imports = try? await parts.imports.all()
    do {
      // 取り込みの途中の音は、録音として直さない
      try await recovery.run(except: Set((imports ?? []).compactMap { $0.audio?.name }))
    } catch {
      // 直せなくても音声は残っている。新しい録音は始められるようにする
      parts.log.record("前の録音を直せない: \(describeWithoutContent(error))")
    }
    let recorder = recorder
    let transcriptionTask = Task(priority: .utility) { [transcription] in
      await transcription.run()
    }
    self.transcriptionTask = transcriptionTask
    let draftTask = Task(priority: .utility) { [draft] in await draft.run() }
    self.draftTask = draftTask
    tasks = [
      Task { [pipeline] in await pipeline.run(recorder.events) },
      transcriptionTask,
      draftTask,
      Task(priority: .utility) { [speaker] in await speaker.run() },
      Task(priority: .utility) { [translation] in await translation.run() },
      Task(priority: .utility) { [note] in await note.run() },
      Task(priority: .utility) { [doubt] in await doubt.run() },
      Task(priority: .utility) { [division] in await division.run() },
      Task(priority: .utility) { [digest] in await digest.run() },
      Task(priority: .utility) { [question] in await question.run() },
      Task(priority: .background) { await rememberRecordings() },
    ]
    parts.log.record("起動")
    if let imports {
      discardLeftovers(except: imports)
      await resumeImports(imports)
    } else {
      // 続きに使うものが分からないので、何も消さない
      parts.log.record("途中の取り込みを読めない")
    }
  }

  /// 録音中なら止め、記録を書き終える。長くは待たない。書き残しは次の起動で直す。
  public func shutdown(timeout: Duration = .seconds(5)) async {
    isEnding = true
    stopImport?()
    for task in backgroundImports.values { task.cancel() }
    await monitor.stop()
    if await recorder.snapshot().state != .stopped {
      do { try await recorder.stop() } catch { parts.log.record("終了時に録音を閉じられない") }
    }
    // DBに書けないと終わらないので、時間を決めて待つ
    let deadline = ContinuousClock.now + timeout
    while board.currentTalkID != nil, ContinuousClock.now < deadline {
      try? await Task.sleep(for: .milliseconds(20))
    }
    // 受け取るプログラムを残すと、次の起動で同じファイルに2つが書く
    while !receiving.isEmpty, ContinuousClock.now < deadline {
      try? await Task.sleep(for: .milliseconds(20))
    }
    await releaseTranscriber(timeout: timeout)
    for task in tasks { task.cancel() }
    do { try await parts.interruptedWork.prepareToQuit() } catch {
      parts.log.record("終了時に途中の処理を順番待ちに戻せない")
    }
    parts.log.record("終了")
  }

  /// 処理中の区間を待ってからモデルを手放す。残したまま終わると、部品がアプリを異常終了させる。
  private func releaseTranscriber(timeout: Duration) async {
    let (released, signal) = AsyncStream<Void>.makeStream()
    let transcriber = parts.transcriber
    // 手放した後に、書きかけの文がモデルを読み込み直さないようにする
    draftTask?.cancel()
    Task { [transcription, transcriptionTask, draftTask] in
      await draftTask?.value
      await transcription.finish()
      await transcriptionTask?.value
      await transcriber.unload()
      signal.yield()
    }
    let timer = Task {
      try? await Task.sleep(for: timeout)
      signal.finish()
    }
    defer { timer.cancel() }
    // 部品が止まっていても、終了を待たせ続けない
    var iterator = released.makeAsyncIterator()
    if await iterator.next() == nil { parts.log.record("終了時にモデルを手放せない") }
  }

  /// 消した講演の、時間のかかる処理をやめさせる。短い文字起こしと翻訳は、書く先が無いので何も残さず終わる。
  func discardWork(of ids: Set<Talk.ID>) {
    speaker.discard(ids)
    note.discard(ids)
    doubt.discard(ids)
    division.discard(ids)
    question.discard(ids)
  }

  /// 新しくできた講演か、分けないと決めた講演の処理を始める。
  func wakeTalkWorks() {
    transcription.wake()
    speaker.wake()
    translation.wake()
    doubt.wake()
    note.wake()
  }

  /// 分けた後の元の録音では、裏の処理を進めない。
  private func checkIsNotDivided(_ id: Talk.ID) async throws {
    if try await parts.talks.find(id)?.divisionStatus == .applied {
      throw RepositoryError.notAllowed
    }
  }

  // MARK: 状態

  public func recordingState() async -> RecordingState { await recorder.snapshot().state }

  public func sources() -> [AudioSource] { parts.capture.sources() }

  public func preflightItems() async -> [PreflightItem] { await preflight.items() }

  /// 録音の前に、選んだ所の音量を見る。録音中は、録音している音の大きさを返す。
  public func sourceLevel(_ id: AudioSource.ID) async throws -> Double {
    let snapshot = await recorder.snapshot()
    guard snapshot.state == .stopped else { return snapshot.level }
    return try await monitor.check(try source(id))
  }

  /// 書きかけの文だけを、ほかの処理を待たずに読む。変わったかを調べるために使う。
  public nonisolated var latestDraft: TranscriptDraft? { board.draft }

  /// 作っている途中の答え。
  public nonisolated var latestAnswer: AnswerDraft? { board.answer }

  public func live() async -> LiveState {
    let snapshot = await recorder.snapshot()
    let segments = (try? await parts.segments.progress()) ?? []
    let translations = (try? await parts.translations.progress()) ?? []
    let others = [await note.progress, await doubt.progress].compactMap { $0 }
    let works = segments + translations + others
    return LiveState(
      recorder: snapshot,
      talkID: snapshot.state == .stopped ? nil : board.currentTalkID,
      draft: snapshot.state == .stopped || isSuspended ? nil : board.draft,
      warnings: await warnings(snapshot),
      unfinishedSegments: segments.reduce(0) { $0 + $1.unfinished },
      unfinishedTranslations: translations.reduce(0) { $0 + $1.unfinished },
      unfinishedNotes: (try? await parts.notes.countUnfinished()) ?? 0,
      works: works, remaining: await remaining(works),
      preparation: board.preparation, imports: board.imports,
      isSuspended: isSuspended)
  }

  private func remaining(_ works: [WorkProgress]) async -> [RemainingWork] {
    guard !isSuspended, let talks = try? await parts.talks.unfinished(),
      !(talks.isEmpty && works.isEmpty)
    else { return [] }
    var (running, pace) = clock.snapshot(at: parts.now())
    if board.isTranscriptionUnavailable { pace.secondsPerItem[.transcription] = nil }
    let remaining = RemainingRules.estimate(
      talks: talks, works: works, running: running, pace: pace)
    // 通信が切れたか利用上限の間は、いつ進むか分からない
    return await gate.isOpen
      ? remaining : remaining.filter { [.transcription, .speakers].contains($0.kind) }
  }

  private func warnings(_ snapshot: RecorderSnapshot) async -> [ServiceWarning] {
    var warnings: [ServiceWarning] = []
    func warn(_ id: String, _ message: String) { warnings.append(.init(id: id, message: message)) }

    if snapshot.state != .stopped {
      if snapshot.isFileFailing { warn("file", "音声をファイルに書けません。空き容量を確かめてください") }
      let source = snapshot.source
      if snapshot.isSourceUnavailable {
        let message =
          switch source?.kind {
          case .broadcast, .broadcastFromStart: "配信につないでいます。つながると録音に戻ります"
          case .app, .system: "「\(source?.name ?? "")」の音を待っています。鳴り始めると録音に戻ります"
          default: "使えるマイクがありません。つなぐと録音に戻ります"
          }
        warn("source", message)
      } else if source?.kind.isBroadcast != true, let heardAt = snapshot.heardAt,
        // 配信の音は数秒ぶんずつ届く。途切れは取り込みの側で見分ける
        parts.now().timeIntervalSince(heardAt) >= Self.noSoundSeconds
      {
        warn("noSound", "「\(source?.name ?? "")」から音が届かず、録音できていません。停止して、始め直してください")
      } else if snapshot.isSourceSwitched {
        warn("switched", "マイクが外れたため「\(source?.name ?? "")」に切り替えました")
      }
      if await pipeline.isSilenceWarning { warn("silence", "1分以上、声が入っていません") }
      warnings += currentDeviceWarnings()
    }
    if board.isDatabaseFailing { warn("database", "記録を保存できません。音声の録音は続いています") }
    if board.isTranscriptionUnavailable {
      warn("transcription", "文字起こしが動きません。モデルのファイルを確かめてください。音声は残ります")
    }
    switch await gate.currentProblem {
    case .usageLimit: warn("claude", "Claudeの利用上限に達しました。15分ごとに再開を試します")
    case .offline: warn("claude", "通信が切れています。戻ると翻訳とノートを再開します")
    case .notLoggedIn: warn("claude", "Claudeにログインしていません。翻訳とノートは順番待ちです")
    default: break
    }
    if isSuspended { warn("suspended", "録音だけを続けています。ほかの処理は後回しです") }
    return warnings
  }

  /// 空き容量と電源は急には変わらないので、10秒ごとに調べる。
  private func currentDeviceWarnings() -> [ServiceWarning] {
    let date = parts.now()
    if abs(date.timeIntervalSince(deviceCheckedAt)) >= 10 {
      deviceCheckedAt = date
      deviceWarnings = []
      if let bytes = try? parts.device.freeBytes(), DeviceRules.isDiskWarning(freeBytes: bytes) {
        deviceWarnings.append(.init(id: "disk", message: "空き容量が2GB未満です"))
      }
      let power = parts.device.power()
      if DeviceRules.isPowerWarning(power) {
        deviceWarnings.append(
          .init(id: "power", message: "電源が無く、電池の残りが\(power.percent ?? 0)%です"))
      }
    }
    return deviceWarnings
  }

  // MARK: 録音の操作

  public func start(_ talk: TalkInfo, sourceID: AudioSource.ID) async throws {
    try await start(talk, from: try source(sourceID))
  }

  func start(
    _ talk: TalkInfo, from source: AudioSource, broadcastStart: Date? = nil
  ) async throws {
    let state = await recorder.snapshot().state
    guard state == .stopped else { throw RecorderError.notAllowed(.start, state) }
    guard let bytes = try? parts.device.freeBytes(), DeviceRules.canStart(freeBytes: bytes) else {
      throw ServiceError.notEnoughSpace
    }
    await monitor.stop()
    deviceCheckedAt = .distantPast
    try await recorder.start(talk: talk, source: source, broadcastStart: broadcastStart)
    parts.log.record("録音を開始")
  }

  public func pause() async throws {
    try await checkCaughtUp()
    try await recorder.pause()
  }

  /// 配信に追いつく前は、押した位置と聞いている位置が合わず、止めた間の音も大きく抜ける。
  private func checkCaughtUp() async throws {
    let snapshot = await recorder.snapshot()
    guard snapshot.state == .stopped || !snapshot.isCatchingUp else {
      throw ServiceError.busy("配信の最初から受け取っている途中です。追いついてから、もう一度押してください")
    }
  }

  public func resume() async throws { try await recorder.resume() }

  /// 「次の講演」を押した位置を覚える。返す位置を `next` か `unmark` に渡す。
  public func mark() async throws -> AudioPosition {
    try await checkCaughtUp()
    return try await recorder.mark()
  }

  public func unmark(_ position: AudioPosition) async { await recorder.unmark(position) }

  public func next(_ talk: TalkInfo, at position: AudioPosition? = nil) async throws {
    if position == nil { try await checkCaughtUp() }
    try await recorder.next(talk: talk, at: position)
  }

  public func stop() async throws {
    try await recorder.stop()
    parts.log.record("録音を停止")
  }

  /// 録音だけを続け、文字起こし、話者の判定、翻訳、ノートを後回しにするか。
  public func setSuspended(_ suspended: Bool) async {
    isSuspended = suspended
    await transcription.setSuspended(suspended)
    await draft.setSuspended(suspended)
    await speaker.setSuspended(suspended)
    await translation.setSuspended(suspended)
    await note.setSuspended(suspended)
    await doubt.setSuspended(suspended)
    await division.setSuspended(suspended)
    await digest.setSuspended(suspended)
    await question.setSuspended(suspended)
  }

  private func source(_ id: AudioSource.ID) throws -> AudioSource {
    guard let source = parts.capture.sources().first(where: { $0.id == id }) else {
      throw ServiceError.sourceNotFound
    }
    return source
  }

  // MARK: 講演

  public var cursor: String { board.cursor }

  /// `cursor` の続き。続きが分からなければnilで、画面はすべて読み直す。
  public func updates(after cursor: String) async throws -> ServiceUpdates? {
    guard let (changes, next) = board.changes(after: cursor) else { return nil }
    var updates = ServiceUpdates(cursor: next)
    let unique = Set(changes)
    updates.hasDigests = unique.contains(.digests)
    let segmentIDs = unique.compactMap { if case .segment(let id) = $0 { id } else { nil } }
    if !segmentIDs.isEmpty {
      updates.segments = try await parts.segments.find(segmentIDs)
      let found = Set(updates.segments.map(\.id))
      updates.removedSegments = segmentIDs.filter { !found.contains($0) }
      updates.translations = Self.bySegment(
        try await parts.translations.find(segmentIDs: segmentIDs))
      updates.doubts = Self.bySegment(
        try await parts.doubts.find(segmentIDs: segmentIDs), in: updates.segments)
    }
    for case .talk(let id) in unique {
      guard let talk = try await parts.talks.find(id) else {
        updates.removedTalks.append(id)
        continue
      }
      updates.talks.append(talk)
      updates.pauses[talk.sessionID] = try await parts.pauses.all(sessionID: talk.sessionID)
      updates.speakers[id] = try await parts.speakers.all(talkID: id)
      updates.photos[talk.sessionID] = try await parts.photos.all(sessionID: talk.sessionID)
    }
    updates.questionTalks = unique.compactMap {
      if case .questions(let id) = $0 { id } else { nil }
    }
    return updates
  }

  public func talks() async throws -> [Talk] { try await parts.talks.all() }

  public func talk(_ id: Talk.ID) async throws -> TalkDetail {
    guard let talk = try await parts.talks.find(id) else { throw RepositoryError.notFound }
    let segments = try await parts.segments.all(talkID: id)
    var origin: Talk?
    var siblings: [Talk] = []
    if let originID = talk.originID {
      origin = try await parts.talks.find(originID)
      siblings = try await parts.divisions.divided(from: originID)
    }
    return TalkDetail(
      talk: talk, segments: segments,
      translations: Self.bySegment(try await parts.translations.all(talkID: id)),
      pauses: try await parts.pauses.all(sessionID: talk.sessionID),
      speakers: try await parts.speakers.all(talkID: id),
      doubts: Self.bySegment(try await parts.doubts.all(talkID: id), in: segments),
      photos: try await parts.photos.all(sessionID: talk.sessionID),
      note: talk.noteFile.flatMap { try? parts.noteStore.read($0) },
      divisionParts: talk.divisionStatus == nil ? [] : try await parts.divisions.parts(talkID: id),
      divided: try await parts.divisions.divided(from: id),
      origin: origin, siblings: siblings,
      videoURL: try await parts.imports.videoKey(sessionID: talk.sessionID)?
        .videoURL(at: talk.start.seconds))
  }

  public func rename(_ id: Talk.ID, _ info: TalkInfo) async throws {
    try await parts.talks.rename(id, name: info.name, language: info.language)
    if board.currentTalkID == id { await recorder.rename(talk: info) }
    board.add(.talk(id))
  }

  /// 区間の文を直す。録音中でもできる。`text` がnilなら、機械が文字にした文に戻す。
  ///
  /// 訳は自動で作り直す。ノートは作り直さない。
  public func edit(_ id: Segment.ID, text: String?, base: String) async throws {
    try await save(id, text: try text.map(Self.normalize), base: base)
  }

  /// 文を消す。直した文を空にするだけなので、原文と音声は残り、`edit` で元に戻せる。
  public func remove(_ id: Segment.ID, base: String) async throws {
    try await save(id, text: "", base: base)
  }

  private func save(_ id: Segment.ID, text: String?, base: String) async throws {
    let segment = try await parts.segments.edit(
      id, text: text, base: base, isTranslationNeeded: TranslationRules.isNeeded)
    board.add(.segment(id))
    board.add(.talk(segment.talkID))
    await translation.edited(id)
  }

  private static func normalize(_ text: String) throws -> String {
    guard let normalized = TranscriptEdit.normalize(text) else {
      throw ServiceError.invalid(
        "文は1文字から\(TranscriptEdit.maximumLength)文字までで入れてください")
    }
    return normalized
  }

  /// 失敗した文字起こし、翻訳、怪しい所の確認、ノートだけをやり直す。
  public func retry(_ id: Talk.ID) async throws {
    try await checkIsNotDivided(id)
    let segments = try await parts.segments.all(talkID: id)
    if segments.contains(where: { $0.status == .failed }) {
      try await parts.segments.retryFailed(talkID: id)
      transcription.wake()
      // 抜けていた原文が増えるので、ノートも作り直す
      if let talk = try await parts.talks.find(id), talk.end != nil {
        try? await note.remake(id)
        if talk.doubtStatus != nil { try? await doubt.request(id) }
      }
    } else if try await parts.talks.find(id)?.doubtStatus == .failed {
      try await doubt.request(id)
    }
    try await translation.retry(id)
    try await note.retry(id)
    try await parts.questions.retryFailed(talkID: id)
    question.wake()
    board.add(.questions(id))
    for segment in segments { board.add(.segment(segment.id)) }
  }

  public func remakeNote(_ id: Talk.ID) async throws {
    try await checkIsNotDivided(id)
    try await note.remake(id)
  }

  public func split(_ id: Talk.ID, from segmentID: Segment.ID) async throws -> Talk {
    let created = try await parts.talks.split(id, from: segmentID)
    board.add(.talk(id))
    board.add(.talk(created.id))
    speaker.wake()
    doubt.wake()
    note.wake()
    return created
  }

  // MARK: 聞き取りが怪しい所

  /// まだ探していない講演の、聞き取りが怪しい所を探す。
  public func findDoubts(_ id: Talk.ID) async throws {
    guard try await parts.talks.find(id) != nil else { throw RepositoryError.notFound }
    try await checkIsNotDivided(id)
    try await doubt.request(id)
  }

  /// いくつかの文と、怪しい所を確かめた印を、まとめて変える。1つでもできなければ、何も変えない。
  public func change(_ id: Talk.ID, _ change: TranscriptChange) async throws {
    let edits = try change.edits.map {
      TranscriptChange.Edit(
        segmentID: $0.segmentID, text: try $0.text.map(Self.normalize), base: $0.base)
    }
    let changed = try await parts.doubts.apply(
      .init(edits: edits, checked: change.checked, reopened: change.reopened), talkID: id,
      isTranslationNeeded: TranslationRules.isNeeded)
    for id in changed { board.add(.segment(id)) }
    board.add(.talk(id))
    for edit in edits { await translation.edited(edit.segmentID) }
  }

  /// 自動の直しを戻し、戻せた数を返す。自動で直した後に本人が直した文は変えない。
  public func undoFixes(_ id: Talk.ID, _ doubtIDs: Set<Doubt.ID>) async throws -> Int {
    guard try await parts.talks.find(id) != nil else { throw RepositoryError.notFound }
    let (undone, changed) = try await parts.doubts.undoFixes(
      doubtIDs, talkID: id, isTranslationNeeded: TranslationRules.isNeeded)
    for id in changed { board.add(.segment(id)) }
    board.add(.talk(id))
    for id in changed { await translation.edited(id) }
    return undone.count
  }

  // MARK: 話者

  /// 判定していないか、失敗した講演の話者を判定する。ノートは作り直さない。
  public func identifySpeakers(_ id: Talk.ID) async throws {
    guard try await parts.talks.find(id) != nil else { throw RepositoryError.notFound }
    try await checkIsNotDivided(id)
    try await parts.speakers.request(talkID: id)
    board.add(.talk(id))
    speaker.wake()
  }

  /// 話者の名前を変える。空なら「話者1」のような初めの名前に戻す。ノートは作り直さない。
  public func renameSpeaker(_ number: Int, of id: Talk.ID, name: String) async throws {
    guard let name = Speaker.normalize(name) else {
      throw ServiceError.invalid("話者の名前は\(Speaker.maximumNameLength)文字までです")
    }
    let moved = try await parts.speakers.rename(number, talkID: id, name: name)
    for segmentID in moved { board.add(.segment(segmentID)) }
    board.add(.talk(id))
  }

  private static func bySegment(_ translations: [Translation]) -> [Segment.ID: Translation] {
    Dictionary(translations.map { ($0.segmentID, $0) }, uniquingKeysWith: { $1 })
  }

  private static func bySegment(
    _ doubts: [Doubt], in segments: [Segment]
  ) -> [Segment.ID: [Doubt]] {
    let texts = Dictionary(
      segments.map { ($0.id, $0.currentText ?? "") }, uniquingKeysWith: { $1 })
    return Dictionary(
      grouping: DoubtRules.current(doubts, texts: texts), by: \.content.segmentID)
  }

  // MARK: まとめと用語

  public func digests() async throws -> [Digest] { try await parts.digests.all() }

  public func createDigest(_ talkIDs: [Talk.ID]) async throws -> Digest {
    var ids: [Talk.ID] = []
    for id in talkIDs where !ids.contains(id) { ids.append(id) }
    guard ids.count >= 2 else { throw ServiceError.invalid("講演を2つ以上選んでください") }
    for id in ids {
      guard let talk = try await parts.talks.find(id) else { throw RepositoryError.notFound }
      guard talk.noteStatus == .done, talk.noteFile != nil else {
        throw ServiceError.invalid("ノートができている講演だけをまとめられます")
      }
    }
    let created = try await parts.digests.create(talkIDs: ids, at: parts.now())
    board.add(.digests)
    digest.wake()
    return created
  }

  public func terms() async throws -> [Term] { try await parts.terms.all() }

  public func createTerm(_ content: Term.Content) async throws -> Term {
    try await parts.terms.create(content)
  }

  public func updateTerm(_ id: Term.ID, _ content: Term.Content) async throws {
    try await parts.terms.update(id, content)
  }

  public func deleteTerm(_ id: Term.ID) async throws { try await parts.terms.delete(id) }

  // MARK: 本人

  public nonisolated var owner: String? { parts.owner.load() }

  /// このMacでTailscaleにログインしている人を、本人として登録する。
  public func registerOwner() async throws {
    guard let login = await parts.external.tailscaleUser() else {
      throw ServiceError.tailscaleUserUnknown
    }
    try parts.owner.save(login)
  }
}
