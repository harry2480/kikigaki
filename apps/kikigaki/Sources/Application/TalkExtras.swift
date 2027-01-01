import Domain
import Foundation

/// 終わった講演の音声。全部を読み込まず、要る所だけを読む。
public struct TalkAudio: Sendable {
  public let range: AudioRange
  private let file: String
  private let store: any AudioFileStore

  init(range: AudioRange, file: String, store: any AudioFileStore) {
    self.range = range
    self.file = file
    self.store = store
  }

  func part(_ range: AudioRange) -> TalkAudio { .init(range: range, file: file, store: store) }

  public func read(_ range: AudioRange) throws -> [Int16] { try store.read(file, range: range) }
}

// 講演を後から使うための機能(F15)。録音中の処理には関わらない。
extension KikigakiService {
  // MARK: 質問

  public func questions(_ id: Talk.ID) async throws -> [Question] {
    try await parts.questions.all(talkID: id)
  }

  public func ask(_ id: Talk.ID, _ text: String) async throws -> Question {
    let text = try Self.questionText(text)
    guard try await parts.talks.find(id) != nil else { throw RepositoryError.notFound }
    guard
      try await parts.segments.all(talkID: id).contains(where: { $0.currentText?.isEmpty == false })
    else { throw ServiceError.invalid("文字にした文がまだ無いので、質問できません") }
    let created = try await parts.questions.create(talkID: id, text: text, at: parts.now())
    board.add(.questions(id))
    question.wake()
    return created
  }

  /// 答えるのをやめる。できた所までは残す。すでに終わっていれば、そのまま返す。
  public func stopQuestion(_ id: Question.ID) async throws -> Question {
    let partial = board.answer.flatMap { $0.questionID == id && !$0.text.isEmpty ? $0.text : nil }
    guard let stopped = try await parts.questions.stop(id, partial: partial) else {
      return try await foundQuestion(id)
    }
    // 記録を変えてからやめさせ、やめた仕事が後から書き換えないようにする
    question.stop(id)
    board.add(.questions(stopped.talkID))
    return stopped
  }

  /// 同じ質問に、もう一度答える。
  public func redoQuestion(_ id: Question.ID) async throws -> Question {
    guard let redone = try await parts.questions.redo(id) else {
      _ = try await foundQuestion(id)
      throw ServiceError.invalid("この質問には、今答えています。終わるか、止めてからやり直してください")
    }
    board.add(.questions(redone.talkID))
    await question.restart(id)
    return redone
  }

  /// 最後の質問を書き直して、答え直す。後に続くやり取りを消さないよう、最後の質問だけに限る。
  public func rewriteQuestion(_ id: Question.ID, _ text: String) async throws -> Question {
    let text = try Self.questionText(text)
    guard let rewritten = try await parts.questions.rewrite(id, text: text) else {
      _ = try await foundQuestion(id)
      throw ServiceError.invalid("書き直せるのは、答え終わった最後の質問だけです")
    }
    board.add(.questions(rewritten.talkID))
    await question.restart(id)
    return rewritten
  }

  /// 質問と答えをすべて消す。答えている途中なら、それもやめる。
  public func clearQuestions(_ id: Talk.ID) async throws {
    guard try await parts.talks.find(id) != nil else { throw RepositoryError.notFound }
    for deleted in try await parts.questions.deleteAll(talkID: id) { question.stop(deleted) }
    board.add(.questions(id))
  }

  private func foundQuestion(_ id: Question.ID) async throws -> Question {
    guard let found = try await parts.questions.find(id) else { throw RepositoryError.notFound }
    return found
  }

  private static func questionText(_ text: String) throws -> String {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty, text.count <= 1_000 else {
      throw ServiceError.invalid("質問は1文字から1000文字までで入れてください")
    }
    return text
  }

  // MARK: 音声の再生

  public func audio(_ id: Talk.ID) async throws -> TalkAudio {
    guard let talk = try await parts.talks.find(id),
      let session = try await parts.sessions.find(talk.sessionID)
    else { throw RepositoryError.notFound }
    guard let end = talk.end, let range = AudioRange(start: talk.start, end: end) else {
      throw RepositoryError.notAllowed
    }
    return TalkAudio(range: range, file: session.audioFile, store: parts.audio)
  }

  /// `position` を話している文の、短い音。本人のスマホに渡してよいのはこれだけ。
  public func clip(_ id: Talk.ID, at position: AudioPosition) async throws -> TalkAudio {
    let whole = try await audio(id)
    let segments = try await parts.segments.all(talkID: id).map(\.range)
    guard let range = ClipRules.range(at: position, segments: segments, talk: whole.range) else {
      throw RepositoryError.notFound
    }
    return whole.part(range)
  }

  // MARK: 音声ファイルの取り込み

  /// 受け取ったファイルを書く場所。使い終わったら `discardUpload` を呼ぶ。
  public func makeUpload(fileName: String, bytes: Int64) async throws -> URL {
    try await checkCanPrepare()
    try checkFreeSpace(for: bytes)
    return try parts.importer.makeUpload(fileName: fileName)
  }

  func checkFreeSpace(for bytes: Int64) throws {
    guard let free = try? parts.device.freeBytes(), DeviceRules.canStart(freeBytes: free - bytes)
    else {
      throw ServiceError.busy("取り込むと空き容量が5GB未満になるため、取り込めません")
    }
  }

  public nonisolated func discardUpload(_ upload: URL) { parts.importer.discard(upload) }

  /// 録音と同じ形に変え、順につないで1つの講演として加える。
  /// `firstEndedAt` は、初めのファイルの音の最後の時刻。
  /// `hasManyTalks` なら、文字にした後で講演の区切りを探す。
  public func importAudio(
    _ uploads: [URL], _ info: TalkInfo, firstEndedAt: Date, hasManyTalks: Bool = false
  ) async throws -> Talk {
    try await checkCanPrepare()
    isPreparing = true
    defer { finishPreparing() }
    return try await addTalk(
      uploads, info, firstEndedAt: firstEndedAt, hasManyTalks: hasManyTalks)
  }

  func addTalk(
    _ uploads: [URL], _ info: TalkInfo, firstEndedAt: Date, hasManyTalks: Bool
  ) async throws -> Talk {
    let (parts, board) = (parts, board)
    let talk = try await Task.detached(priority: .utility) {
      let file = try parts.importer.adopt(
        uploads, firstEndedAt: firstEndedAt, now: parts.now()
      ) { board.preparation = .init(step: .converting, fraction: $0) }
      let startedAt = file.modifiedAt.addingTimeInterval(-file.length.seconds)
      // ここから後で落ちても、次の起動で録音と同じように直せる
      let session = try await parts.sessions.create(
        startedAt: startedAt, microphone: "取り込み", audioFile: file.name)
      let ranges = try await Self.cut(
        file.name, from: .zero, to: file.length, parts, board)
      let talk = try await parts.talks.add(
        sessionID: session.id, name: info.name, language: info.language,
        start: .zero, end: file.length, startedAt: startedAt,
        segments: ranges.map { ($0, startedAt.addingTimeInterval($0.start.seconds)) },
        hasManyTalks: hasManyTalks)
      try await parts.sessions.end(session.id, at: file.modifiedAt)
      return talk
    }.value
    announce(talk)
    parts.log.record("音声を取り込み: 講演\(talk.id)")
    return talk
  }

  // MARK: 文字起こしし直す

  /// 同じ音声から別の講演を作る。元の講演の原文とノートは変えない。
  public func reprocess(_ id: Talk.ID, language: SpeechLanguage) async throws -> Talk {
    try await checkCanPrepare()
    isPreparing = true
    defer { finishPreparing() }
    guard let talk = try await parts.talks.find(id),
      let session = try await parts.sessions.find(talk.sessionID)
    else { throw RepositoryError.notFound }
    guard let end = talk.end, talk.start < end else { throw RepositoryError.notAllowed }
    let timeline = RecordingTimeline(
      talk: talk, segments: try await parts.segments.all(talkID: id),
      pauses: try await parts.pauses.all(sessionID: session.id))
    let (parts, board) = (parts, board)
    let created = try await Task.detached(priority: .utility) {
      let ranges = try await Self.cut(session.audioFile, from: talk.start, to: end, parts, board)
      return try await parts.talks.add(
        sessionID: session.id, name: "\(talk.displayName) (再処理)", language: language,
        start: talk.start, end: end, startedAt: talk.startedAt,
        segments: ranges.map { ($0, timeline.date(at: $0.start) ?? talk.startedAt) },
        hasManyTalks: false)
    }.value
    announce(created)
    parts.log.record("文字起こしし直し: 講演\(id)から講演\(created.id)")
    return created
  }

  private static func cut(
    _ file: String, from start: AudioPosition, to end: AudioPosition, _ parts: Dependencies,
    _ board: ActivityBoard
  ) async throws -> [AudioRange] {
    var ranges: [AudioRange] = []
    board.preparation = .init(step: .cutting, fraction: 0)
    try await SpeechCutter.cutFile(
      file, from: start, to: end, in: parts.audio, detector: try? await parts.makeDetector(),
      onProgress: { board.preparation = .init(step: .cutting, fraction: $0) },
      { ranges.append($0) })
    return ranges
  }

  func finishPreparing() {
    isPreparing = false
    board.preparation = nil
  }

  func checkCanPrepare() async throws {
    guard await recorder.snapshot().state == .stopped else {
      throw ServiceError.busy("録音中はできません。停止してからやり直してください")
    }
    guard !isPreparing else {
      throw ServiceError.busy("ほかの音声を準備しています。終わってからやり直してください")
    }
  }

  private func announce(_ talk: Talk) {
    board.add(.talk(talk.id))
    transcription.wake()
  }

  // MARK: 削除

  /// 講演を記録ごと消し、ファイルをゴミ箱に入れる。1つでも消せなければ、何も消さない。
  /// 文字起こしやノート作成の途中なら、消してからやめさせる。
  public func deleteTalks(_ ids: Set<Talk.ID>) async throws {
    guard !ids.isEmpty else { throw ServiceError.invalid("消す講演を選んでください") }
    try await checkCanPrepare()
    // 消している音声から、取り込みや文字起こしのし直しを始めさせない
    isPreparing = true
    defer { isPreparing = false }
    let discarder = parts.discarder
    var origins: Set<Talk.ID> = []
    for id in ids {
      if let origin = try await parts.talks.find(id)?.originID { origins.insert(origin) }
    }
    do {
      try await parts.talks.delete(ids) { try discarder.discard($0) }
    } catch RepositoryError.notAllowed {
      throw ServiceError.busy(
        "録音中か、作っている途中のまとめに使う講演があるため、削除していません。終わってからやり直してください")
    }
    discardWork(of: ids)
    // 分けた講演がすべて消えると、元の講演の状態が変わる
    for id in ids.union(origins) { board.add(.talk(id)) }
    parts.log.record("講演を削除: \(ids.sorted().map(String.init).joined(separator: "、"))")
  }

  // MARK: スライド写真

  /// 撮った時刻の位置に写真を結び付ける。講演の外の時刻なら、始まりか終わりに寄せる。
  public func addPhoto(_ id: Talk.ID, _ data: Data, takenAt: Date) async throws -> Photo {
    guard let format = ImageFormat(data: data) else {
      throw ServiceError.invalid("JPEG、PNG、WebPの写真だけを追加できます")
    }
    guard let talk = try await parts.talks.find(id) else { throw RepositoryError.notFound }
    let pauses = try await parts.pauses.all(sessionID: talk.sessionID)
    let timeline = RecordingTimeline(
      talk: talk, segments: try await parts.segments.all(talkID: id), pauses: pauses)
    let paused = pauses.first {
      talk.contains($0.position) && $0.pausedAt <= takenAt
        && takenAt < $0.resumedAt ?? .distantFuture
    }
    var position = max(
      talk.start, paused?.position ?? timeline.position(at: takenAt) ?? talk.start)
    if let end = talk.end, end <= position {
      position = max(talk.start, AudioPosition(frames: end.frames - 1))
    }
    let file = try parts.photoStore.save(data, format: format)
    do {
      let photo = try await parts.photos.create(
        sessionID: talk.sessionID, position: position, takenAt: takenAt, file: file)
      board.add(.talk(id))
      return photo
    } catch {
      try? parts.photoStore.delete(file)
      throw error
    }
  }

  public func photo(_ id: Photo.ID) async throws -> (data: Data, format: ImageFormat) {
    guard let photo = try await parts.photos.find(id) else { throw RepositoryError.notFound }
    let data = try parts.photoStore.read(photo.file)
    guard let format = ImageFormat(data: data) else { throw RepositoryError.corrupted("写真") }
    return (data, format)
  }

  public func deletePhoto(_ id: Photo.ID) async throws {
    guard let photo = try await parts.photos.find(id) else { throw RepositoryError.notFound }
    try await parts.photos.delete(id)
    try? parts.photoStore.delete(photo.file)
    for talk in try await parts.talks.all()
    where talk.sessionID == photo.sessionID && talk.contains(photo.position) {
      board.add(.talk(talk.id))
    }
  }
}
