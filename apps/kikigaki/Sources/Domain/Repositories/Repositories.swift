import Foundation

public enum RepositoryError: Error, Equatable {
  case notFound
  /// 原文はすでに保存されている。上書きしない。
  case originalAlreadySaved
  /// 保存されている値を読み取れない。
  case corrupted(String)
  /// 今の状態ではできない。
  case notAllowed
  /// 直し始めた後に、ほかの画面で直されている。
  case editedElsewhere
}

/// 講演と一緒に消すファイルの名前。すでに無いものも含む。
public struct DiscardedFiles: Equatable, Sendable {
  public var audio: [String] = []
  public var notes: [String] = []
  public var photos: [String] = []

  public init(audio: [String] = []) { self.audio = audio }
}

public protocol SessionRepository: Sendable {
  /// `broadcast` は、録音しているYouTubeの配信。
  func create(
    startedAt: Date, microphone: String, audioFile: String, broadcast: VideoLink?
  ) async throws -> Session
  func end(_ id: Session.ID, at date: Date) async throws
  func find(_ id: Session.ID) async throws -> Session?
  func all() async throws -> [Session]
}

extension SessionRepository {
  public func create(
    startedAt: Date, microphone: String, audioFile: String
  ) async throws -> Session {
    try await create(
      startedAt: startedAt, microphone: microphone, audioFile: audioFile, broadcast: nil)
  }
}

public protocol TalkRepository: Sendable {
  func create(
    sessionID: Session.ID, name: String, language: SpeechLanguage,
    start: AudioPosition, startedAt: Date
  ) async throws -> Talk
  /// 音声がそろっている講演を、区間ごと一度に加え、文字起こし、話者の判定、怪しい所の確認、
  /// ノートを順番待ちにする。`hasManyTalks` なら、講演の区切り探しも順番待ちにする。
  /// 後から印を付けると、その前にノートを作り始めることがあるため、一度に保存する。
  func add(
    sessionID: Session.ID, name: String, language: SpeechLanguage,
    start: AudioPosition, end: AudioPosition, startedAt: Date,
    segments: [(range: AudioRange, startedAt: Date)], hasManyTalks: Bool
  ) async throws -> Talk
  /// 講演を終え、話者の判定、怪しい所の確認、ノート作成を順番待ちにする。
  func end(_ id: Talk.ID, at position: AudioPosition) async throws
  func rename(_ id: Talk.ID, name: String, language: SpeechLanguage) async throws
  func find(_ id: Talk.ID) async throws -> Talk?
  /// `segmentID` から後ろを新しい講演に分け、両方のノートを順番待ちにする。音声、原文、話者は変えない。
  func split(_ id: Talk.ID, from segmentID: Segment.ID) async throws -> Talk
  /// 講演と、それに付くすべての記録を消す。すでに無い講演は無視する。
  ///
  /// 録音中か、作っているまとめに使っている講演が1つでもあれば `notAllowed` で失敗する。
  /// 処理の途中でも消す。その後に届いた結果は、書く先が無いので捨てられる。
  /// 音声は、同じ録音の講演がほかに残っていれば消さない。
  /// `discard` にはファイルを片付ける処理を渡す。失敗すると、記録も消さない。
  func delete(
    _ ids: Set<Talk.ID>, discard: @escaping @Sendable (DiscardedFiles) throws -> Void
  ) async throws
  /// 新しい順。
  func all() async throws -> [Talk]
  /// 終わった講演のうち、話者の判定、区切り探し、怪しい所の確認、ノート作成のどれかが残っているもの。
  /// 分けた後の元の講演は、処理を進めないので含まない。
  func unfinished() async throws -> [Talk]
}

public protocol SegmentRepository: Sendable {
  func append(talkID: Talk.ID, range: AudioRange, startedAt: Date) async throws -> Segment
  /// 1件取り出し、「処理中」にする。録音中のものを先に、その中では古い順。`excluding` はやり直しを待っているもの。
  func claimNext(excluding: Set<Segment.ID>) async throws -> Segment?
  /// 原文を保存して「完了」にする。原文がすでにあれば失敗する。
  func complete(_ id: Segment.ID, text: String) async throws
  /// 失敗を1回数え、「順番待ち」か「失敗」にする。
  func recordFailure(_ id: Segment.ID, willRetry: Bool) async throws
  /// 失敗に数えず、「処理中」を「順番待ち」に戻す。
  func release(_ id: Segment.ID) async throws
  /// 「失敗」を「順番待ち」に戻す。
  func retryFailed(talkID: Talk.ID) async throws
  /// まだ文字になっていない区間がある講演の、進み具合。
  func progress() async throws -> [WorkProgress]
  /// 原文を残したまま、直した文を別に保存する。`text` がnilか原文と同じなら、原文に戻す。
  ///
  /// `base` は直し始めたときの文。今の文と違えば `editedElsewhere` で失敗し、何も変えない。
  /// 前の文の訳は捨てて順番待ちにし、作り始めたノートには直した文が入っていないことを記録する。
  func edit(
    _ id: Segment.ID, text: String?, base: String,
    isTranslationNeeded: @escaping @Sendable (String) -> Bool
  ) async throws -> Segment
  /// 文を `first` とその残りの2つに分け、後ろを新しい文にする。機械の原文と音声は変えない。
  ///
  /// `base` は分けるときに見えていた文。訳は両方とも作り直す。分け目が合わなければ `notAllowed` で失敗する。
  func cut(
    _ id: Segment.ID, first: String, base: String, at position: AudioPosition,
    isTranslationNeeded: @escaping @Sendable (String) -> Bool
  ) async throws -> (first: Segment, second: Segment)
  /// 分けた文と、その前の文の分け目を動かす。
  func moveStart(
    of id: Segment.ID, to position: AudioPosition
  ) async throws -> (first: Segment, second: Segment)
  /// 分けた文を前の文につなぐ。話者は前の文のものになり、`id` の文は無くなる。つないだ文を返す。
  func joinToPrevious(
    _ id: Segment.ID, isTranslationNeeded: @escaping @Sendable (String) -> Bool
  ) async throws -> Segment
  /// 音声の順。
  func all(talkID: Talk.ID) async throws -> [Segment]
  func find(_ ids: [Segment.ID]) async throws -> [Segment]
}

public protocol InterruptedWorkRepository: Sendable {
  /// 起動時に「処理中」をすべて「順番待ち」へ戻す。話者の判定だけは「失敗」にする。
  /// 判定の部品が落ちたのが原因なら、戻すと起動のたびに落ちて、録音できなくなるため。
  func requeueInterrupted() async throws
  /// アプリをきちんと終える前に呼ぶ。話者の判定を順番待ちへ戻し、取り込みを始めた回数を0にする。
  /// 呼ばれないまま終わったら、部品が落ちたとみなす。
  func prepareToQuit() async throws
}

extension SegmentRepository {
  public func claimNext() async throws -> Segment? { try await claimNext(excluding: []) }
}

public protocol SpeakerRepository: Sendable {
  /// 話者の判定が順番待ちで、文字起こしがすべて終わった講演のうち、一番古いものを「処理中」にする。
  func claimNext() async throws -> Talk?
  /// 「処理中」のものだけを変える。
  func setStatus(_ status: ProcessingStatus, talkID: Talk.ID) async throws
  /// 話者を文に付けて「完了」にする。前の話者と名前は捨てる。
  func complete(talkID: Talk.ID, numbers: [Segment.ID: Int]) async throws
  /// 判定していないか、失敗した講演を順番待ちにする。
  func request(talkID: Talk.ID) async throws
  /// 名前を変え、作り始めたノートには入っていないことを記録する。空なら名前を付けていない状態に戻す。
  /// 同じ名前の話者がいれば、その人にまとめ、話者の番号が変わった文を返す。
  @discardableResult
  func rename(_ number: Int, talkID: Talk.ID, name: String) async throws -> [Segment.ID]
  /// 話者を付け終えた講演の、いくつかの文の話者を替える。1つでも替えられなければ、何も変えない。
  func assign(_ speaker: SpeakerChoice, to ids: [Segment.ID], talkID: Talk.ID) async throws
  /// 番号の順。文が無くなった話者も、付け直せるように残す。
  func all(talkID: Talk.ID) async throws -> [Speaker]
}

public protocol DoubtRepository: Sendable {
  /// 怪しい所の確認が順番待ちで、文字起こしがすべて終わった講演のうち、一番古いものを「処理中」にする。
  func claimNext(excluding: Set<Talk.ID>) async throws -> Talk?
  /// 「処理中」のものだけを変える。
  func setStatus(_ status: ProcessingStatus, talkID: Talk.ID) async throws
  /// まだ確かめていない所を、見つけた所に入れ替えて「完了」にし、印が変わった文の番号を返す。
  /// 確かめ終えた所は残し、もう一度見つかっても加えない。
  /// `sure` の語句は、同じ書き込みの中で文も直す。本人が直した文と、前に戻した語句は直さない。
  func complete(
    talkID: Talk.ID, doubts: [Doubt.Content], sure: Set<String>,
    isTranslationNeeded: @escaping @Sendable (String) -> Bool
  ) async throws -> Set<Segment.ID>
  /// 自動の直しを戻して確かめていない所にし、戻した所と、変わった文の番号を返す。
  /// 自動で直した後に本人が直した文は、変えずに残す。戻した語句は、もう自動では直さない。
  func undoFixes(
    _ ids: Set<Doubt.ID>, talkID: Talk.ID,
    isTranslationNeeded: @escaping @Sendable (String) -> Bool
  ) async throws -> (undone: Set<Doubt.ID>, changed: Set<Segment.ID>)
  /// 終わった講演を順番待ちにする。すでに順番待ちか処理中なら `notAllowed` で失敗する。
  func request(talkID: Talk.ID) async throws
  func all(talkID: Talk.ID) async throws -> [Doubt]
  func find(segmentIDs: [Segment.ID]) async throws -> [Doubt]
  /// 文と印をまとめて変え、変わった文の番号を返す。1つでも変えられなければ、何も変えない。
  /// 文の変え方は `SegmentRepository.edit` と同じ。
  func apply(
    _ change: TranscriptChange, talkID: Talk.ID,
    isTranslationNeeded: @escaping @Sendable (String) -> Bool
  ) async throws -> Set<Segment.ID>
}

public protocol DivisionRepository: Sendable {
  /// 区切り探しが順番待ちで、文字起こしと話者の判定が終わった講演のうち、一番古いものを「処理中」にする。
  func claimNext(excluding: Set<Talk.ID>) async throws -> Talk?
  /// 「処理中」のものだけを変える。
  func setStatus(_ status: DivisionStatus, talkID: Talk.ID) async throws
  /// 候補を保存して「完了」にする。「処理中」でなければ失敗する。
  func complete(talkID: Talk.ID, parts: [DivisionPart]) async throws
  /// 終わった講演を順番待ちにする。探している途中か、すでに分けていれば `notAllowed` で失敗する。
  func request(talkID: Talk.ID) async throws
  /// 候補を捨て、分けない講演に戻す。すでに分けていれば `notAllowed` で失敗する。
  func dismiss(talkID: Talk.ID) async throws
  /// 候補。分けた後は、分けた範囲。
  func parts(talkID: Talk.ID) async throws -> [DivisionPart]
  /// この講演を分けてできた講演。音声の順。
  func divided(from talkID: Talk.ID) async throws -> [Talk]
  /// 範囲ごとに、文、訳、怪しい所、話者を写した講演を作り、ノートを順番待ちにする。
  /// 元の講演は変えずに残す。分けた講演がすべて消えると、元の講演は分ける前に戻る。
  func apply(talkID: Talk.ID, parts: [DivisionPart]) async throws -> [Talk]
}

public protocol PauseRepository: Sendable {
  func begin(sessionID: Session.ID, at position: AudioPosition, date: Date) async throws
  /// まだ再開していない一時停止を終える。
  func end(sessionID: Session.ID, at date: Date) async throws
  func all(sessionID: Session.ID) async throws -> [Pause]
}

public protocol TermRepository: Sendable {
  func all() async throws -> [Term]
  func create(_ content: Term.Content) async throws -> Term
  func update(_ id: Term.ID, _ content: Term.Content) async throws
  func delete(_ id: Term.ID) async throws
}

public protocol NoteRepository: Sendable {
  /// ノートが順番待ちで、文字起こしと話者の判定がすべて終わった講演のうち、一番古いものを「処理中」にする。
  /// 前に作り始めた後で文が直されていれば、作り終えた部分も捨てる。
  func claimNext(excluding: Set<Talk.ID>) async throws -> Talk?
  func setStatus(_ status: ProcessingStatus, talkID: Talk.ID) async throws
  func complete(talkID: Talk.ID, file: String) async throws
  /// 作り終えた部分。やり直すときに使う。
  func parts(talkID: Talk.ID) async throws -> [NotePart]
  func savePart(_ part: NotePart, talkID: Talk.ID) async throws
  /// 作り直しのため、作り終えた部分を捨てて順番待ちにする。ノートのファイルは残す。
  func restart(talkID: Talk.ID) async throws
  func countUnfinished() async throws -> Int
}

public protocol TranslationRepository: Sendable {
  /// 原文があって訳の記録が無い区間に、記録を作る。`isNeeded` がfalseなら訳さずに完了とする。
  func enqueueMissing(isNeeded: @escaping @Sendable (String) -> Bool) async throws
  /// 順番待ちの原文。録音中のものを先に、その中では古い順。
  func pending(excluding: Set<Segment.ID>, limit: Int) async throws -> [TranslationSource]
  /// 渡したもののうち、順番待ちで文も変わっていないものを「処理中」にして返す。
  func begin(_ sources: [TranslationSource]) async throws -> [TranslationSource]
  // 訳している間に文が直されると「処理中」でなくなる。下の3つは、そのときは何もしない
  /// 失敗に数えず、「順番待ち」に戻す。
  func release(_ segmentIDs: [Segment.ID]) async throws
  func complete(_ texts: [Segment.ID: String], model: String) async throws
  /// 失敗を1回数え、「順番待ち」か「失敗」にする。
  func recordFailure(_ segmentID: Segment.ID, willRetry: Bool) async throws
  func all(talkID: Talk.ID) async throws -> [Translation]
  func find(segmentIDs: [Segment.ID]) async throws -> [Translation]
  /// `segmentID` より前の、同じ講演の近い訳を、古い順に `limit` 件まで。
  func previous(before segmentID: Segment.ID, limit: Int) async throws -> [TranslatedText]
  func retryFailed(talkID: Talk.ID) async throws
  /// まだ訳していない文がある講演の、進み具合。
  func progress() async throws -> [WorkProgress]
}

public protocol DigestRepository: Sendable {
  func create(talkIDs: [Talk.ID], at date: Date) async throws -> Digest
  /// 順番待ちのうち、一番古いものを「処理中」にする。
  func claimNext(excluding: Set<Digest.ID>) async throws -> Digest?
  func setStatus(_ status: ProcessingStatus, id: Digest.ID) async throws
  func complete(_ id: Digest.ID, body: String) async throws
  /// 新しい順。
  func all() async throws -> [Digest]
}

public protocol QuestionRepository: Sendable {
  func create(talkID: Talk.ID, text: String, at date: Date) async throws -> Question
  /// 順番待ちのうち、一番古いものを「処理中」にする。
  func claimNext(excluding: Set<Question.ID>) async throws -> Question?
  /// 「処理中」のものだけを変える。止められていれば何もしない。
  func setStatus(_ status: ProcessingStatus, id: Question.ID) async throws
  /// 「処理中」のものだけに答えを入れる。止められていれば何もしない。
  func complete(_ id: Question.ID, answer: String, suggestions: [String]) async throws
  func retryFailed(talkID: Talk.ID) async throws
  /// 答えるのをやめ、できた所までを答えにする。答え直していたときは、前の答えに戻す。
  /// 答え終わっていればnil。
  func stop(_ id: Question.ID, partial: String?) async throws -> Question?
  /// もう一度答える順番に入れる。前の答えは、次の答えができるまで残す。答えている途中ならnil。
  func redo(_ id: Question.ID) async throws -> Question?
  /// 最後の質問を書き直し、答えを消して順番に入れる。答えている途中か、後に質問があればnil。
  func rewrite(_ id: Question.ID, text: String) async throws -> Question?
  func find(_ id: Question.ID) async throws -> Question?
  /// 講演の質問と答えをすべて消し、消した番号を返す。
  func deleteAll(talkID: Talk.ID) async throws -> [Question.ID]
  /// 古い順。
  func all(talkID: Talk.ID) async throws -> [Question]
}

public protocol PhotoRepository: Sendable {
  func create(
    sessionID: Session.ID, position: AudioPosition, takenAt: Date, file: String
  ) async throws -> Photo
  func find(_ id: Photo.ID) async throws -> Photo?
  func delete(_ id: Photo.ID) async throws
  /// 音声の順。
  func all(sessionID: Session.ID) async throws -> [Photo]
}

extension SegmentRepository {
  /// まだ文字になっていない区間の数。
  public func countUnfinished() async throws -> Int {
    try await progress().reduce(0) { $0 + $1.unfinished }
  }
}

extension TranslationRepository {
  /// まだ訳していない文の数。
  public func countUnfinished() async throws -> Int {
    try await progress().reduce(0) { $0 + $1.unfinished }
  }
}
