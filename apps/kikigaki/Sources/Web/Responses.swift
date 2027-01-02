import Application
import Domain
import Foundation

// 画面に返す形。受け取る側の型は Public/api.js のJSDocに書く。

struct LiveResponse: Encodable, Equatable {
  struct Warning: Encodable, Equatable {
    let id: String
    let message: String
  }

  struct Work: Encodable, Equatable {
    let talkId: Int64
    let kind: WorkProgress.Kind
    let done: Int
    let total: Int
  }

  /// 処理が終わるまでの、およその時間。
  struct Remaining: Encodable, Equatable {
    let talkId: Int64
    let kind: WorkProgress.Kind
    /// 切り上げた分。何度も送り直さないよう、秒は送らない。
    let minutes: Int
  }

  struct Preparation: Encodable, Equatable {
    let step: PreparationProgress.Step
    /// 分からなければnil。
    let percent: Int?

    init(_ progress: PreparationProgress) {
      step = progress.step
      percent = progress.fraction.map { Int(min(1, max(0, $0)) * 100) }
    }
  }

  /// 裏で進める取り込みと、その結果。
  struct Import: Encodable, Equatable {
    let id: Int64
    let title: String
    /// 進めている途中だけ。
    let preparation: Preparation?
    /// できた講演。
    let talkId: Int64?
    /// 取り込めなかった理由。
    let problem: String?
    /// 前の起動の続き。
    let isResuming: Bool

    init(_ item: BackgroundImport) {
      id = item.id
      title = item.title
      isResuming = item.isResumed
      if case .running(let now) = item.state {
        preparation = .init(now)
      } else {
        preparation = nil
      }
      if case .done(let id) = item.state { talkId = id } else { talkId = nil }
      if case .failed(let reason) = item.state { problem = reason } else { problem = nil }
    }
  }

  /// 話している途中の、書きかけの文。
  struct Draft: Encodable, Equatable {
    let talkId: Int64
    let position: Double
    let at: Date
    let text: String
  }

  let state: RecordingState
  let label: String
  let talkId: Int64?
  let talkName: String
  let language: SpeechLanguage?
  let source: String?
  /// 保存した音の長さ(秒)。
  let seconds: Int
  /// 音の大きさ(dBFS)。
  let level: Int
  let draft: Draft?
  let warnings: [Warning]
  let unfinishedSegments: Int
  let unfinishedTranslations: Int
  let unfinishedNotes: Int
  let works: [Work]
  /// 見積もれるものだけ。
  let remaining: [Remaining]
  /// 画面が待っている、ファイルの取り込みや文字起こしのし直しの準備。していなければnil。
  let preparation: Preparation?
  let imports: [Import]
  let isSuspended: Bool
  /// 配信に追いつくまでに受け取る、音のおよその長さ(秒)。追いついていればnil。
  let behindSeconds: Int?

  init(_ live: LiveState) {
    let recorder = live.recorder
    let isStopped = recorder.state == .stopped
    state = recorder.state
    label = recorder.state.label
    talkId = live.talkID
    talkName = isStopped ? "" : recorder.talk?.name ?? ""
    language = isStopped ? nil : recorder.talk?.language
    source = isStopped ? nil : recorder.source?.name
    seconds = isStopped ? 0 : Int(recorder.length.seconds)
    level = Int(recorder.level.rounded())
    draft = live.draft.map {
      .init(talkId: $0.talkID, position: $0.start.seconds, at: $0.startedAt, text: $0.text)
    }
    warnings = live.warnings.map { .init(id: $0.id, message: $0.message) }
    unfinishedSegments = live.unfinishedSegments
    unfinishedTranslations = live.unfinishedTranslations
    unfinishedNotes = live.unfinishedNotes
    works = live.works.map {
      .init(talkId: $0.talkID, kind: $0.kind, done: $0.done, total: $0.total)
    }
    remaining = live.remaining.map {
      .init(
        talkId: $0.talkID, kind: $0.kind, minutes: max(1, Int(($0.seconds / 60).rounded(.up))))
    }
    preparation = live.preparation.map(Preparation.init)
    imports = live.imports.map(Import.init)
    isSuspended = live.isSuspended
    behindSeconds =
      isStopped || !recorder.isCatchingUp
      ? nil
      : recorder.broadcastTime.map { max(0, Int(Date().timeIntervalSince($0))) }
  }
}

struct StateResponse: Encodable {
  struct Language: Encodable {
    let id: SpeechLanguage
    let label: String
  }

  struct Check: Encodable {
    let id: String
    let label: String
    /// 確認中はnil。
    let ok: Bool?
    let message: String

    init(_ item: PreflightItem) {
      id = item.kind.rawValue
      label = item.kind.label
      ok = item.result?.isOK
      message = item.result?.message ?? "確認中"
    }
  }

  let cursor: String
  let live: LiveResponse
  let sources: [AudioSource]
  let languages: [Language]
  let checks: [Check]
  let isOwnerRegistered: Bool
  /// 動かしているコンピューターの呼び名。
  let host = HostComputer.name
  /// Mac自身のブラウザか。
  let isLocal: Bool
  /// 画面のファイルの版。
  let pageVersion: String
}

struct DoubtResponse: Encodable {
  let id: Int64
  let phrase: String
  let candidates: [String]
  let reason: String
  let isChecked: Bool
  /// 自動で直した所。
  let isAutomatic: Bool

  init(_ doubt: Doubt) {
    id = doubt.id
    phrase = doubt.content.phrase
    candidates = doubt.content.candidates
    reason = doubt.content.reason
    isChecked = doubt.isChecked
    isAutomatic = doubt.isAutomatic
  }
}

struct SegmentResponse: Encodable {
  let id: Int64
  let talkId: Int64
  /// 音声ファイルの中の場所(秒)。
  let position: Double
  /// 区間の長さ(秒)。
  let seconds: Double
  let at: Date
  /// 今の文。直した文があれば、それを返す。
  let text: String?
  /// 機械が文字にした文。文を直したときだけ返す。
  let original: String?
  /// 話者の番号。判定していないか、分からなければnil。
  let speaker: Int?
  /// 分けた文の、分ける前の始まり(秒)。続きの文と同じ値なら、1つに戻せる。
  let whole: Double?
  let status: ProcessingStatus
  let translation: String?
  let translationStatus: ProcessingStatus?
  /// 聞き取りが怪しい所。確かめ終えたものも含む。
  let doubts: [DoubtResponse]

  init(_ segment: Segment, _ translation: Translation?, _ doubts: [Doubt]?) {
    id = segment.id
    talkId = segment.talkID
    position = segment.range.start.seconds
    seconds = segment.range.seconds
    at = segment.startedAt
    text = segment.currentText
    original = segment.editedText == nil ? nil : segment.spelledText
    speaker = segment.speaker
    whole = segment.wholeStart?.seconds
    status = segment.status
    self.translation = translation?.text
    translationStatus = translation?.status
    self.doubts = (doubts ?? []).map(DoubtResponse.init)
  }
}

struct TalkResponse: Encodable {
  struct PauseMark: Encodable {
    let id: Int64
    let position: Double
    let pausedAt: Date
    let resumedAt: Date?
  }

  struct SpeakerName: Encodable {
    let number: Int
    /// 付けていなければ空。
    let name: String
    let displayName: String
  }

  let id: Int64
  let name: String
  let displayName: String
  let language: SpeechLanguage
  let languageLabel: String
  let startedAt: Date
  /// 録音中はnil。
  let seconds: Double?
  let noteStatus: ProcessingStatus?
  let noteStatusLabel: String
  let hasNote: Bool
  /// 直した文か話者が、今のノートに入っていない。
  let isNoteOutdated: Bool
  /// 話者の判定の状態。判定していなければnil。
  let speakerStatus: ProcessingStatus?
  /// 怪しい所を探す処理の状態。探していなければnil。
  let doubtStatus: ProcessingStatus?
  /// 複数の講演に分ける作業の状態。分けない講演はnil。
  let divisionStatus: DivisionStatus?
  /// 分けてできた講演の、元の録音。
  let originId: Int64?
  /// 一覧では空。
  let speakers: [SpeakerName]
  /// 音声ファイルの中の、講演の始まり(秒)。
  let start: Double
  /// 一覧では空。
  let pauses: [PauseMark]
  /// 一覧では空。
  let photos: [PhotoResponse]

  init(
    _ talk: Talk, pauses: [Pause] = [], photos: [Photo] = [], speakers: [Speaker] = []
  ) {
    id = talk.id
    name = talk.name
    displayName = talk.displayName
    language = talk.language
    languageLabel = talk.language.label
    startedAt = talk.startedAt
    seconds = talk.end.map { $0.seconds - talk.start.seconds }
    noteStatus = talk.noteStatus
    noteStatusLabel = talk.noteStatus?.label ?? "録音中"
    hasNote = talk.noteFile != nil
    isNoteOutdated = talk.noteStatus == .done && talk.isEditedSinceNote
    speakerStatus = talk.speakerStatus
    doubtStatus = talk.doubtStatus
    divisionStatus = talk.divisionStatus
    originId = talk.originID
    self.speakers = speakers.map {
      .init(number: $0.number, name: $0.name, displayName: $0.displayName)
    }
    start = talk.start.seconds
    self.pauses =
      pauses
      .filter { talk.start <= $0.position && $0.position <= (talk.end ?? $0.position) }
      .map {
        .init(
          id: $0.id, position: $0.position.seconds, pausedAt: $0.pausedAt,
          resumedAt: $0.resumedAt)
      }
    self.photos = photos.filter { talk.contains($0.position) }.map(PhotoResponse.init)
  }
}

struct PhotoResponse: Encodable {
  let id: Int64
  let position: Double
  let takenAt: Date

  init(_ photo: Photo) {
    id = photo.id
    position = photo.position.seconds
    takenAt = photo.takenAt
  }
}

/// 作っている途中の答え。
struct AnswerResponse: Encodable {
  let questionId: Int64
  let talkId: Int64
  let text: String

  init(_ answer: AnswerDraft) {
    questionId = answer.questionID
    talkId = answer.talkID
    text = answer.text
  }
}

struct QuestionResponse: Encodable {
  let id: Int64
  let text: String
  let answer: String?
  let isStopped: Bool
  let suggestions: [String]
  let createdAt: Date
  let status: ProcessingStatus

  init(_ question: Question) {
    id = question.id
    text = question.text
    answer = question.answer
    isStopped = question.isStopped
    suggestions = question.suggestions
    createdAt = question.createdAt
    status = question.status
  }
}

struct TalkDetailResponse: Encodable {
  /// 1つの講演の、初めと終わりの文の番号。
  struct Part: Encodable {
    let first: Int64
    let last: Int64
    let name: String
    let isRepeated: Bool
    let isSure: Bool
  }

  let talk: TalkResponse
  let segments: [SegmentResponse]
  /// ノートのMarkdown。
  let note: String?
  /// 複数の講演に分ける候補。分けた後は、分けた範囲。
  let divisionParts: [Part]
  /// この録音を分けてできた講演。
  let divided: [TalkResponse]
  /// 分ける前の録音。
  let origin: TalkResponse?
  /// 同じ録音を分けてできた講演。この講演も含む。
  let siblings: [TalkResponse]
  /// YouTubeの元の動画。
  let videoUrl: String?

  init(_ detail: TalkDetail) {
    talk = TalkResponse(
      detail.talk, pauses: detail.pauses, photos: detail.photos, speakers: detail.speakers)
    segments = detail.segments.map {
      SegmentResponse($0, detail.translations[$0.id], detail.doubts[$0.id])
    }
    note = detail.note
    divisionParts = detail.divisionParts.map {
      .init(
        first: $0.first, last: $0.last, name: $0.name, isRepeated: $0.isRepeated,
        isSure: $0.isSure)
    }
    divided = detail.divided.map { TalkResponse($0) }
    origin = detail.origin.map { TalkResponse($0) }
    siblings = detail.siblings.map { TalkResponse($0) }
    videoUrl = detail.videoURL
  }
}

struct UpdatesResponse: Encodable {
  let segments: [SegmentResponse]
  let removedSegments: [Int64]
  let talks: [TalkResponse]
  let removedTalks: [Int64]
  let hasDigests: Bool
  let questionTalks: [Int64]

  init(_ updates: ServiceUpdates) {
    segments = updates.segments.map {
      SegmentResponse($0, updates.translations[$0.id], updates.doubts[$0.id])
    }
    removedSegments = updates.removedSegments
    talks = updates.talks.map {
      TalkResponse(
        $0, pauses: updates.pauses[$0.sessionID] ?? [], photos: updates.photos[$0.sessionID] ?? [],
        speakers: updates.speakers[$0.id] ?? [])
    }
    removedTalks = updates.removedTalks
    questionTalks = updates.questionTalks
    hasDigests = updates.hasDigests
  }

  var isEmpty: Bool {
    segments.isEmpty && removedSegments.isEmpty && talks.isEmpty && removedTalks.isEmpty
      && !hasDigests
      && questionTalks.isEmpty
  }
}

struct TermResponse: Encodable {
  let id: Int64
  let heard: String
  let written: String
  let note: String

  init(_ term: Term) {
    id = term.id
    heard = term.content.heard
    written = term.content.written
    note = term.content.note
  }
}

struct DigestResponse: Encodable {
  let id: Int64
  let talkIds: [Int64]
  let body: String?
  let createdAt: Date
  let status: ProcessingStatus
  let statusLabel: String

  init(_ digest: Digest) {
    id = digest.id
    talkIds = digest.talkIDs
    body = digest.body
    createdAt = digest.createdAt
    status = digest.status
    statusLabel = digest.status.label
  }
}

/// 始める前に見せる、動画か配信の中身。
/// 前に取り込んだか、録音した音。
struct KnownSourceResponse: Encodable {
  let name: String
  /// 取り込んだ日時が分からなければnil。
  let addedAt: Date?
  /// 消した講演ならnil。
  let talkId: Int64?

  init(_ source: KnownSource) {
    name = source.name
    addedAt = source.addedAt
    talkId = source.talkID
  }
}

struct VideoInfoResponse: Encodable {
  let title: String
  let state: String
  let seconds: Double?
  let known: KnownSourceResponse?

  init(_ video: Video, known: KnownSource?) {
    self.known = known.map(KnownSourceResponse.init)
    title = String(video.title.prefix(200))
    state =
      switch video.state {
      case .upcoming: "upcoming"
      case .live: "live"
      case .finished: "finished"
      }
    seconds = video.seconds
  }
}

/// YouTubeから受け取るプログラムの様子。
struct VideoToolResponse: Encodable {
  let version: String?
  let isUpdating: Bool
  let problem: String?

  init(_ tool: VideoTool) {
    version = tool.version
    isUpdating = tool.isUpdating
    problem = tool.problem
  }
}
