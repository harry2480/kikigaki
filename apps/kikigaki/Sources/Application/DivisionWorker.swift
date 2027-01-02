import Domain
import Foundation

/// 1つの録音に入った複数の講演の、区切りの候補を探す。分けるのは、本人が確かめてから。
public actor DivisionWorker {
  private let divisions: any DivisionRepository
  private let segments: any SegmentRepository
  private let gate: LanguageModelGate
  private let log: any ActivityLog
  private let now: @Sendable () -> Date
  private let clock: WorkClock
  /// 候補ができたか、分けないと決まったときにも呼ぶ。
  private let onChange: @Sendable (Talk.ID) -> Void

  private var retries = RetryBook<Talk.ID>()
  private var isSuspended = false
  private let loop = WorkLoop()
  private let running = RunningWork()

  public init(
    divisions: any DivisionRepository, segments: any SegmentRepository, gate: LanguageModelGate,
    log: any ActivityLog, now: @escaping @Sendable () -> Date = { Date() },
    clock: WorkClock = .init(),
    onChange: @escaping @Sendable (Talk.ID) -> Void = { _ in }
  ) {
    self.divisions = divisions
    self.segments = segments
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

  public func request(_ id: Talk.ID) async throws {
    try await divisions.request(talkID: id)
    retries.clear(id)
    await gate.reset()
    onChange(id)
    wake()
  }

  /// 分けずに使う。探している途中なら、やめる。
  public func dismiss(_ id: Talk.ID) async throws {
    // 記録を変えてからやめさせ、やめた仕事が後から書き換えないようにする
    try await divisions.dismiss(talkID: id)
    retries.clear(id)
    running.cancel(itemID: id)
    onChange(id)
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
    guard let talk = try? await divisions.claimNext(excluding: retries.resting(at: now()))
    else { return false }
    return await running.run(talk.id, itemID: talk.id) { await self.process(talk) }
  }

  private func process(_ talk: Talk) async -> Bool {
    var isDone = false
    clock.start(.division, talk, at: now())
    onChange(talk.id)
    defer {
      clock.stop(.division, isDone: isDone, at: now())
      onChange(talk.id)
    }
    do {
      let parts = try await find(in: talk)
      if parts.count <= 1, talk.noteStatus == .pending {
        // 1つの講演だけなら、確かめるのを待たずにノートへ進む
        try await divisions.dismiss(talkID: talk.id)
      } else {
        try await divisions.complete(talkID: talk.id, parts: parts)
      }
      retries.clear(talk.id)
      log.record("講演の区切りを確認: 講演\(talk.id)、\(parts.count)件")
      isDone = true
      return true
    } catch  where Task.isCancelled {
      // 分けずに使うと決めたか、消された。アプリの終了なら、次の起動で探し直す
      return true
    } catch let error as LanguageModelError where error.isTemporary {
      try? await divisions.setStatus(.pending, talkID: talk.id)
      return false
    } catch {
      let willRetry = retries.fail(talk.id, at: now())
      try? await divisions.setStatus(willRetry ? .pending : .failed, talkID: talk.id)
      log.record("講演の区切りの確認に失敗: 講演\(talk.id)、\(describeWithoutContent(error))")
      return true
    }
  }

  private func find(in talk: Talk) async throws -> [DivisionPart] {
    let spoken = try await segments.all(talkID: talk.id).filter { $0.currentText?.isEmpty == false }
    let lengths = spoken.map { $0.currentText?.count ?? 0 }
    let order = spoken.map(\.id)
    var found: [DivisionPart] = []
    var start = 0
    while start < spoken.count {
      let window = DivisionRules.window(lengths, from: start)
      var parts = DivisionRules.clean(
        try await request(Prompts.divisionInput(Array(spoken[window]), from: talk.start)),
        order: Array(order[window]))
      start = window.upperBound
      // 途中で切れたかもしれない最後の講演は、次に続きと合わせて読み直す
      if start < spoken.count, parts.count > 1, let last = parts.popLast(),
        let next = order.firstIndex(of: last.first)
      {
        start = next
      }
      found += parts
    }
    return found
  }

  private func request(_ input: String) async throws -> [DivisionPart] {
    let response = try await gate.respond(
      to: .init(
        model: .sonnet, instructions: Prompts.division, input: input,
        schema: Prompts.divisionSchema, timeout: NoteRules.timeout))
    struct Response: Decodable {
      struct Item: Decodable {
        let first: Int64
        let last: Int64
        let title: String
        let speaker: String
        let repeated: Bool
        let sure: Bool
      }
      let talks: [Item]
    }
    guard let decoded = try? JSONDecoder().decode(Response.self, from: Data(response.utf8))
    else { throw LanguageModelError.failed("講演の区切りの形が決まりと違います") }
    return decoded.talks.map {
      .init(
        first: $0.first, last: $0.last,
        name: DivisionRules.name(title: $0.title, speaker: $0.speaker),
        isRepeated: $0.repeated, isSure: $0.sure)
    }
  }
}
