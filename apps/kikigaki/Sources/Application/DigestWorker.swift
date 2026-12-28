import Domain
import Foundation

/// 複数の講演のノートを1つにまとめる。元のノートと原文は変えない。
public actor DigestWorker {
  static let timeout: TimeInterval = 600

  private let digests: any DigestRepository
  private let talks: any TalkRepository
  private let terms: any TermRepository
  private let store: any NoteStore
  private let gate: LanguageModelGate
  private let log: any ActivityLog
  private let now: @Sendable () -> Date
  private let onChange: @Sendable () -> Void

  private var retries = RetryBook<Digest.ID>()
  private var isSuspended = false
  private let loop = WorkLoop()

  public init(
    digests: any DigestRepository, talks: any TalkRepository, terms: any TermRepository,
    store: any NoteStore, gate: LanguageModelGate, log: any ActivityLog,
    now: @escaping @Sendable () -> Date = { Date() },
    onChange: @escaping @Sendable () -> Void = {}
  ) {
    self.digests = digests
    self.talks = talks
    self.terms = terms
    self.store = store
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

  public func run() async {
    await loop.run { await processAll() }
  }

  func processAll() async {
    while !Task.isCancelled, !isSuspended, await gate.isOpen, await processNext() {}
  }

  private func processNext() async -> Bool {
    guard let digest = try? await digests.claimNext(excluding: retries.resting(at: now()))
    else { return false }
    onChange()
    defer { onChange() }
    do {
      var notes: [(name: String, text: String)] = []
      for id in digest.talkIDs {
        guard let talk = try await talks.find(id), let file = talk.noteFile else {
          throw RepositoryError.notFound
        }
        notes.append((talk.displayName, NoteRules.withoutOriginal(try store.read(file))))
      }
      let body = try await gate.respond(
        to: .init(
          model: .sonnet, instructions: Prompts.digest,
          input: Prompts.digestInput(notes, terms: try await terms.all()),
          timeout: Self.timeout))
      try await digests.complete(digest.id, body: body)
      retries.clear(digest.id)
      return true
    } catch let error as LanguageModelError where error.isTemporary {
      try? await digests.setStatus(.pending, id: digest.id)
      return false
    } catch {
      let willRetry = retries.fail(digest.id, at: now())
      try? await digests.setStatus(willRetry ? .pending : .failed, id: digest.id)
      log.record("まとめに失敗: \(digest.id)、\(describeWithoutContent(error))")
      return true
    }
  }
}
