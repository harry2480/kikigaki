import Domain
import Foundation

/// 終わった講演から、聞き取りを誤っていそうな所を探し、確実なものだけを直す。録音は待たせない。
public actor DoubtWorker {
  private let doubts: any DoubtRepository
  private let segments: any SegmentRepository
  private let terms: any TermRepository
  private let gate: LanguageModelGate
  private let log: any ActivityLog
  private let now: @Sendable () -> Date
  private let clock: WorkClock
  /// 探し始めたときと、終わったときに呼ぶ。印の変わった文も渡す。
  private let onChange: @Sendable (Talk.ID, Set<Segment.ID>) -> Void

  private var retries = RetryBook<Talk.ID>()
  /// 途中まで調べた講演の、渡した文章と返事。やり直すときに、同じ文章をもう一度送らない。
  private var answered: [Talk.ID: [String: [DoubtRules.Found]]] = [:]
  private var isSuspended = false
  /// 探していない間はnil。15分ぶんずつを1つずつ数える。
  private(set) var progress: WorkProgress? {
    didSet { if let progress { clock.step(progress, at: now()) } }
  }
  private let loop = WorkLoop()
  private let running = RunningWork()

  public init(
    doubts: any DoubtRepository, segments: any SegmentRepository, terms: any TermRepository,
    gate: LanguageModelGate, log: any ActivityLog,
    now: @escaping @Sendable () -> Date = { Date() },
    clock: WorkClock = .init(),
    onChange: @escaping @Sendable (Talk.ID, Set<Segment.ID>) -> Void = { _, _ in }
  ) {
    self.doubts = doubts
    self.segments = segments
    self.terms = terms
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

  /// 探していない講演か、探し終えた講演を、もう一度探す。まだ確かめていない所は、探し終えたときに入れ替わる。
  public func request(_ id: Talk.ID) async throws {
    try await doubts.request(talkID: id)
    retries.clear(id)
    await gate.reset()
    onChange(id, [])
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
    guard let talk = try? await doubts.claimNext(excluding: retries.resting(at: now()))
    else { return false }
    return await running.run(talk.id) { await self.process(talk) }
  }

  private func process(_ talk: Talk) async -> Bool {
    var isDone = false
    clock.start(.doubts, talk, at: now())
    onChange(talk.id, [])
    var changed: Set<Segment.ID> = []
    defer {
      clock.stop(.doubts, isDone: isDone, at: now())
      progress = nil
      onChange(talk.id, changed)
    }
    do {
      let found = try await find(in: talk)
      // 探している間に直された文には、印を付けない
      let texts = Self.texts(try await segments.all(talkID: talk.id))
      let contents = DoubtRules.match(found, texts: texts)
      let sure = AutoFix.phrases(in: found)
      changed = try await doubts.complete(
        talkID: talk.id, doubts: contents, sure: sure,
        isTranslationNeeded: TranslationRules.isNeeded)
      retries.clear(talk.id)
      answered[talk.id] = nil
      log.record("怪しい所を確認: 講演\(talk.id)、\(contents.count)か所")
      isDone = true
      return true
    } catch  where running.isDiscarded(talk.id) {
      retries.clear(talk.id)
      answered[talk.id] = nil
      return true
    } catch let error as LanguageModelError where error.isTemporary {
      try? await doubts.setStatus(.pending, talkID: talk.id)
      return false
    } catch {
      let willRetry = retries.fail(talk.id, at: now())
      if !willRetry { answered[talk.id] = nil }
      try? await doubts.setStatus(willRetry ? .pending : .failed, talkID: talk.id)
      log.record("怪しい所の確認に失敗: 講演\(talk.id)、\(describeWithoutContent(error))")
      return true
    }
  }

  private func find(in talk: Talk) async throws -> [DoubtRules.Found] {
    let spoken = try await segments.all(talkID: talk.id)
      .filter { $0.currentText?.isEmpty == false }
    let terms = try await terms.all()
    var found: [DoubtRules.Found] = []
    let groups = NoteRules.split(spoken, from: talk.start)
    for (index, group) in groups.enumerated() {
      progress = .init(talkID: talk.id, kind: .doubts, done: index, total: groups.count)
      let input = Prompts.doubtsInput(group, title: talk.name, terms: terms, found: found)
      if let known = answered[talk.id]?[input] {
        clock.resume(.doubts)
        found += known
        continue
      }
      let result = try await request(input)
      answered[talk.id, default: [:]][input] = result
      found += result
    }
    return found
  }

  private func request(_ input: String) async throws -> [DoubtRules.Found] {
    let response = try await gate.respond(
      to: .init(
        model: .sonnet, instructions: Prompts.doubts, input: input,
        schema: Prompts.doubtsSchema, timeout: NoteRules.timeout))
    struct Response: Decodable {
      struct Item: Decodable {
        let phrase: String
        let candidates: [String]
        let reason: String
        let ids: [Int64]
        /// 省かれたら、人が確かめる。
        let sure: Bool?
      }
      let doubts: [Item]
    }
    guard let decoded = try? JSONDecoder().decode(Response.self, from: Data(response.utf8))
    else { throw LanguageModelError.failed("怪しい所の形が決まりと違います") }
    return decoded.doubts.map {
      .init(
        phrase: $0.phrase, candidates: $0.candidates, reason: $0.reason, segmentIDs: $0.ids,
        isSure: $0.sure ?? false)
    }
  }

  private static func texts(_ segments: [Segment]) -> [Segment.ID: String] {
    Dictionary(
      uniqueKeysWithValues: segments.compactMap { segment in
        segment.currentText.map { (segment.id, $0) }
      })
  }
}
