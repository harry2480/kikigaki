import Domain
import Foundation

/// 原文を約1分ぶんずつ日本語に訳す。録音と文字起こしを待たせない。
public actor TranslationWorker {
  private let translations: any TranslationRepository
  private let talks: any TalkRepository
  private let terms: any TermRepository
  private let gate: LanguageModelGate
  private let log: any ActivityLog
  private let now: @Sendable () -> Date
  private let onChange: @Sendable ([Segment.ID], Talk.ID) -> Void

  private var retries = RetryBook<Segment.ID>()
  private var isSuspended = false
  private let loop = WorkLoop()

  public init(
    translations: any TranslationRepository, talks: any TalkRepository,
    terms: any TermRepository, gate: LanguageModelGate, log: any ActivityLog,
    now: @escaping @Sendable () -> Date = { Date() },
    onChange: @escaping @Sendable ([Segment.ID], Talk.ID) -> Void = { _, _ in }
  ) {
    self.translations = translations
    self.talks = talks
    self.terms = terms
    self.gate = gate
    self.log = log
    self.now = now
    self.onChange = onChange
  }

  public nonisolated func wake() { loop.wake() }

  public func setSuspended(_ suspended: Bool) {
    isSuspended = suspended
    if !suspended { wake() }
  }

  /// 手動のやり直し。失敗した分だけを順番待ちに戻す。
  public func retry(_ id: Talk.ID) async throws {
    retries = .init()
    try await translations.retryFailed(talkID: id)
    await gate.reset()
    wake()
  }

  /// 文が直された。前の文での失敗を忘れ、すぐに訳し直す。
  public func edited(_ id: Segment.ID) {
    retries.clear(id)
    wake()
  }

  public func run() async {
    await loop.run { await processAll() }
  }

  func processAll() async {
    try? await translations.enqueueMissing(isNeeded: TranslationRules.isNeeded)
    while !Task.isCancelled, !isSuspended, await gate.isOpen, await processNext() {}
  }

  private func processNext() async -> Bool {
    let date = now()
    let resting = retries.resting(at: date)
    guard
      let sources = try? await translations.pending(excluding: resting, limit: 100),
      let ready = await nextBatch(sources, now: date), let first = ready.first,
      let batch = try? await translations.begin(ready)
    else { return false }
    // 選んでいる間にすべて直された。新しい文を選び直す
    guard !batch.isEmpty else { return true }
    let ids = batch.map(\.segmentID)

    do {
      let returned = try await request(batch)
      let (translated, missing) = TranslationRules.match(requested: ids, returned: returned)
      try await translations.complete(
        translated, model: LanguageModelRequest.Model.haiku.rawValue)
      for id in translated.keys { retries.clear(id) }
      if !missing.isEmpty {
        log.record("翻訳の番号が欠けた: \(missing.count)件")
        await fail(missing)
      }
      onChange(ids, first.talkID)
      return true
    } catch let error as LanguageModelError where error.isTemporary {
      try? await translations.release(ids)
      return false
    } catch {
      log.record("翻訳に失敗: \(ids.count)件")
      await fail(ids)
      onChange(ids, first.talkID)
      return true
    }
  }

  /// 録音中の講演がまだ1分ぶんたまっていなければ、その間に終わった講演の残りを進める。
  private func nextBatch(
    _ sources: [TranslationSource], now date: Date
  ) async -> [TranslationSource]? {
    var tried: Set<Talk.ID> = []
    for source in sources where tried.insert(source.talkID).inserted {
      let batch = TranslationRules.batch(
        sources.filter { $0.talkID == source.talkID },
        isTalkEnded: (try? await talks.find(source.talkID))?.end != nil, now: date)
      if !batch.isEmpty { return batch }
    }
    return nil
  }

  private func request(
    _ batch: [TranslationSource]
  ) async throws -> [(id: Segment.ID, text: String)] {
    let previous = try await translations.previousText(before: batch[0].segmentID) ?? ""
    let response = try await gate.respond(
      to: .init(
        model: .haiku, instructions: Prompts.translation,
        input: Prompts.translationInput(
          batch, previous: TranslationRules.lastSentences(previous),
          terms: try await terms.all()),
        schema: Prompts.translationSchema, timeout: TranslationRules.timeout))
    struct Response: Decodable {
      struct Item: Decodable {
        let id: Int64
        let text: String
      }
      let translations: [Item]
    }
    guard let decoded = try? JSONDecoder().decode(Response.self, from: Data(response.utf8))
    else { throw LanguageModelError.failed("翻訳の形が決まりと違います") }
    return decoded.translations.map { ($0.id, $0.text) }
  }

  private func fail(_ ids: [Segment.ID]) async {
    for id in ids {
      let willRetry = retries.fail(id, at: now())
      try? await translations.recordFailure(id, willRetry: willRetry)
    }
  }
}
