import Domain
import Foundation

/// 作っている途中の答え。DBには残さない。
public struct AnswerDraft: Equatable, Sendable {
  public let questionID: Question.ID
  public let talkID: Talk.ID
  /// 初めからここまでの文章。
  public let text: String
}

/// 講演の内容への質問に、原文を根拠にして答える。原文は変えない。
public actor QuestionWorker {
  static let timeout: TimeInterval = 300

  private let questions: any QuestionRepository
  private let segments: any SegmentRepository
  private let speakers: any SpeakerRepository
  private let terms: any TermRepository
  private let gate: LanguageModelGate
  private let log: any ActivityLog
  private let now: @Sendable () -> Date
  private let onDraft: @Sendable (AnswerDraft?) -> Void
  private let onChange: @Sendable (Talk.ID) -> Void

  private var retries = RetryBook<Question.ID>()
  private var isSuspended = false
  private let loop = WorkLoop()
  private let running = RunningWork()

  public init(
    questions: any QuestionRepository,
    segments: any SegmentRepository, speakers: any SpeakerRepository,
    terms: any TermRepository, gate: LanguageModelGate, log: any ActivityLog,
    now: @escaping @Sendable () -> Date = { Date() },
    onDraft: @escaping @Sendable (AnswerDraft?) -> Void = { _ in },
    onChange: @escaping @Sendable (Talk.ID) -> Void = { _ in }
  ) {
    self.questions = questions
    self.segments = segments
    self.speakers = speakers
    self.terms = terms
    self.gate = gate
    self.log = log
    self.now = now
    self.onDraft = onDraft
    self.onChange = onChange
  }

  public nonisolated func wake() { loop.wake() }

  public func setSuspended(_ suspended: Bool) {
    isSuspended = suspended
    if !suspended { wake() }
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
    guard let question = try? await questions.claimNext(excluding: retries.resting(at: now()))
    else { return false }
    return await running.run(question.talkID) { await self.process(question) }
  }

  private func process(_ question: Question) async -> Bool {
    onChange(question.talkID)
    defer {
      onDraft(nil)
      onChange(question.talkID)
    }
    do {
      let spoken = try await segments.all(talkID: question.talkID)
        .filter { $0.currentText?.isEmpty == false }
      let answer = try await gate.respond(
        to: .init(
          model: .sonnet, instructions: Prompts.answer,
          input: Prompts.answerInput(
            question.text, segments: spoken,
            speakers: SpeakerRules.names(try await speakers.all(talkID: question.talkID)),
            terms: try await terms.all()),
          timeout: Self.timeout,
          onText: { [onDraft] text in
            onDraft(.init(questionID: question.id, talkID: question.talkID, text: text))
          }))
      try await questions.complete(question.id, answer: answer)
      retries.clear(question.id)
      return true
    } catch  where running.isDiscarded(question.talkID) {
      retries.clear(question.id)
      return true
    } catch let error as LanguageModelError where error.isTemporary {
      try? await questions.setStatus(.pending, id: question.id)
      return false
    } catch {
      let willRetry = retries.fail(question.id, at: now())
      try? await questions.setStatus(willRetry ? .pending : .failed, id: question.id)
      log.record("質問に失敗: \(question.id)、\(describeWithoutContent(error))")
      return true
    }
  }
}
