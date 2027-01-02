import Domain
import Foundation

/// 終わった講演のノートを、古い順に1つずつ作る。録音を待たせない。
public actor NoteWorker {
  private let notes: any NoteRepository
  private let talks: any TalkRepository
  private let segments: any SegmentRepository
  private let speakers: any SpeakerRepository
  private let terms: any TermRepository
  private let store: any NoteStore
  private let gate: LanguageModelGate
  private let log: any ActivityLog
  private let now: @Sendable () -> Date
  private let clock: WorkClock
  private let onChange: @Sendable (Talk.ID) -> Void

  private var retries = RetryBook<Talk.ID>()
  private var isSuspended = false
  /// 作っていない間はnil。15分ぶんずつの本文と、最後の要約を1つずつ数える。
  private(set) var progress: WorkProgress? {
    didSet { if let progress { clock.step(progress, at: now()) } }
  }
  private let loop = WorkLoop()
  private let running = RunningWork()

  public init(
    notes: any NoteRepository, talks: any TalkRepository, segments: any SegmentRepository,
    speakers: any SpeakerRepository, terms: any TermRepository, store: any NoteStore,
    gate: LanguageModelGate, log: any ActivityLog, now: @escaping @Sendable () -> Date = { Date() },
    clock: WorkClock = .init(),
    onChange: @escaping @Sendable (Talk.ID) -> Void = { _ in }
  ) {
    self.notes = notes
    self.talks = talks
    self.segments = segments
    self.speakers = speakers
    self.terms = terms
    self.store = store
    self.gate = gate
    self.log = log
    self.now = now
    self.clock = clock
    self.onChange = onChange
  }

  public nonisolated func wake() { loop.wake() }

  public func setSuspended(_ suspended: Bool) {
    isSuspended = suspended
    if !suspended { wake() }
  }

  /// 手動のやり直し。作り終えた部分は使い回す。
  public func retry(_ id: Talk.ID) async throws {
    retries.clear(id)
    await gate.reset()
    if try await talks.find(id)?.noteStatus == .failed {
      try await notes.setStatus(.pending, talkID: id)
      onChange(id)
    }
    wake()
  }

  /// 最初から作り直す。前のノートのファイルと原文は残る。
  public func remake(_ id: Talk.ID) async throws {
    try await notes.restart(talkID: id)
    retries.clear(id)
    await gate.reset()
    onChange(id)
    wake()
  }

  /// 消した講演の仕事を、途中でもやめる。
  public nonisolated func discard(_ ids: Set<Talk.ID>) { running.discard(ids) }

  public func run() async {
    await loop.run { await processAll() }
  }

  func processAll() async {
    while !Task.isCancelled, !isSuspended, await gate.isOpen, await processNext() {}
  }

  private func processNext() async -> Bool {
    let resting = retries.resting(at: now())
    guard let talk = try? await notes.claimNext(excluding: resting) else { return false }
    return await running.run(talk.id) { await self.process(talk) }
  }

  private func process(_ talk: Talk) async -> Bool {
    var isDone = false
    clock.start(.note, talk, at: now())
    onChange(talk.id)
    defer {
      clock.stop(.note, isDone: isDone, at: now())
      progress = nil
      onChange(talk.id)
    }
    let startedAt = now()
    do {
      let file = try await makeNote(talk)
      try await notes.complete(talkID: talk.id, file: file)
      retries.clear(talk.id)
      let seconds = Int(now().timeIntervalSince(startedAt))
      log.record("ノートを作成: 講演\(talk.id)、\(seconds)秒")
      isDone = true
      return true
    } catch  where running.isDiscarded(talk.id) {
      retries.clear(talk.id)
      return true
    } catch let error as LanguageModelError where error.isTemporary {
      // 利用上限や通信切れ。失敗に数えず、順番待ちのまま残す
      try? await notes.setStatus(.pending, talkID: talk.id)
      log.record("ノートを後回し: 講演\(talk.id)、\(error)")
      return false
    } catch {
      let willRetry = retries.fail(talk.id, at: now())
      try? await notes.setStatus(willRetry ? .pending : .failed, talkID: talk.id)
      log.record("ノートに失敗: 講演\(talk.id)、\(describeWithoutContent(error))")
      return true
    }
  }

  private func makeNote(_ talk: Talk) async throws -> String {
    let spoken = try await segments.all(talkID: talk.id)
      .filter { $0.currentText?.isEmpty != true }
    let texts = spoken.compactMap(\.currentText)
    let isJapanese =
      talk.language == .japanese
      || texts.filter(JapaneseText.isJapanese).count * 2 > texts.count
    let terms = try await terms.all()
    let names = SpeakerRules.names(try await speakers.all(talkID: talk.id))
    let done = Dictionary(
      uniqueKeysWithValues: try await notes.parts(talkID: talk.id).map { ($0.index, $0.content) })

    if !done.isEmpty { clock.resume(.note) }

    var bodies: [NoteBody] = []
    var summary = NoteSummary()
    if !texts.isEmpty {
      let groups = NoteRules.split(spoken, from: talk.start)
      func report(_ count: Int) {
        progress = .init(talkID: talk.id, kind: .note, done: count, total: groups.count + 1)
      }
      report(0)
      for (index, group) in groups.enumerated() {
        let result = try await part(
          index, of: talk.id, done: done[index],
          instructions: Prompts.noteBody(isJapanese: isJapanese),
          input: Prompts.noteBodyInput(
            group, from: talk.start, speakers: names, terms: terms),
          sections: Prompts.bodySections)
        bodies.append(.init(original: result[0], translation: result[1], doubts: result[2]))
        report(index + 1)
      }
      let whole = bodies.map { $0.translation.isEmpty ? $0.original : $0.translation }
      let result = try await part(
        NotePart.summaryIndex, of: talk.id, done: done[NotePart.summaryIndex],
        instructions: Prompts.noteSummary,
        input: Prompts.noteSummaryInput(whole, terms: terms), sections: Prompts.summarySections)
      summary = .init(
        overview: result[0], points: result[1], digest: result[2], keywords: result[3],
        names: result[4], questions: result[5])
    }

    // 作っている間に名前が変わっていれば、新しい名前を使う
    guard let latest = try await talks.find(talk.id) else { throw RepositoryError.notFound }
    let end = latest.end ?? spoken.last?.range.end ?? latest.start
    let markdown = NoteRules.markdown(
      talk: latest, length: end.seconds - latest.start.seconds, isJapanese: isJapanese,
      summary: summary, bodies: bodies)
    return try store.save(markdown, for: latest)
  }

  /// 1回の呼び出しで作る部分。作り終えていれば、それを使う。
  private func part(
    _ index: Int, of talkID: Talk.ID, done: String?, instructions: String, input: String,
    sections: [String]
  ) async throws -> [String] {
    if let done, let parsed = MarkedSections.parse(done, names: sections) {
      return parsed.map(Self.withoutNone)
    }
    let content = try await gate.respond(
      to: .init(
        model: .sonnet, instructions: instructions, input: input, timeout: NoteRules.timeout))
    guard let parsed = MarkedSections.parse(content, names: sections), !parsed[0].isEmpty
    else { throw LanguageModelError.failed("ノートの形が決まりと違います") }
    try await notes.savePart(.init(index: index, content: content), talkID: talkID)
    return parsed.map(Self.withoutNone)
  }

  private static func withoutNone(_ text: String) -> String {
    ["なし", "- なし", "なし。"].contains(text) ? "" : text
  }

}

/// 失敗の種類だけ。ファイル名には講演名が入るため、ほかの失敗の説明は含めない。
func describeWithoutContent(_ error: any Error) -> String {
  (error as? LanguageModelError).map { "\($0)" } ?? "\(type(of: error))"
}
