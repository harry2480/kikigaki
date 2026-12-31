import Domain
import Foundation

/// 区間を1つずつ文字にする。録音とは独立して動く。
public actor TranscriptionWorker {
  public enum Change: Equatable, Sendable {
    case transcribed(Segment.ID, Talk.ID)
    case failed(Segment.ID, Talk.ID)
    /// 部品が動かない状態になった、または戻った。
    case unavailable(Bool)
  }

  private let segments: any SegmentRepository
  private let talks: any TalkRepository
  private let sessions: any SessionRepository
  private let store: any AudioFileStore
  private let transcriber: any Transcriber
  private let now: @Sendable () -> Date
  private let onChange: @Sendable (Change) -> Void

  /// やり直しを待っている区間と、その時刻。
  private var waiting: [Segment.ID: Date] = [:]
  private var isUnavailable = false
  /// 区間を文字にしている最中か。
  private(set) var isProcessing = false
  private var isSuspended = false
  private var isFinishing = false
  private let loop = WorkLoop()

  public init(
    segments: any SegmentRepository, talks: any TalkRepository, sessions: any SessionRepository,
    store: any AudioFileStore, transcriber: any Transcriber,
    now: @escaping @Sendable () -> Date = { Date() },
    onChange: @escaping @Sendable (Change) -> Void = { _ in }
  ) {
    self.segments = segments
    self.talks = talks
    self.sessions = sessions
    self.store = store
    self.transcriber = transcriber
    self.now = now
    self.onChange = onChange
  }

  /// 新しい区間が入ったことを知らせる。待たずに戻る。
  public nonisolated func wake() {
    loop.wake()
  }

  /// 電池が少ないときなど、録音だけを続けたい間は止める。
  public func setSuspended(_ suspended: Bool) {
    isSuspended = suspended
    if !suspended { wake() }
  }

  /// 新しい区間を始めず、処理中の区間を保存したら `run` を終わらせる。
  public func finish() {
    isFinishing = true
    loop.finish()
  }

  /// 取り消されるか `finish` を呼ばれるまで処理を続ける。
  public func run() async {
    await loop.run { await processAll() }
  }

  /// 今できるものをすべて処理する。
  func processAll() async {
    isProcessing = true
    defer { isProcessing = false }
    while !Task.isCancelled, !isSuspended, !isFinishing, await processNext() {}
  }

  /// 1区間を処理する。続けて次を試してよければtrue。
  private func processNext() async -> Bool {
    let date = now()
    let resting = Set(waiting.filter { $0.value > date }.keys)
    guard let segment = try? await segments.claimNext(excluding: resting) else { return false }
    do {
      let text = try await transcribe(segment)
      try await segments.complete(segment.id, text: text)
      waiting[segment.id] = nil
      setUnavailable(false)
      onChange(.transcribed(segment.id, segment.talkID))
      return true
    } catch TranscriberError.unavailable {
      // 音声のせいではないので失敗に数えない。順番待ちに戻し、後でまとめて試す
      try? await segments.release(segment.id)
      waiting[segment.id] = nil
      await transcriber.unload()
      setUnavailable(true)
      return false
    } catch {
      if let found = try? await segments.find([segment.id]), found.isEmpty {
        // 文字にしている間に講演が消された
        waiting[segment.id] = nil
        return true
      }
      await transcriber.unload()
      let delay = RetryPolicy.delay(afterFailures: segment.failureCount + 1)
      waiting[segment.id] = delay.map { date.addingTimeInterval($0) }
      try? await segments.recordFailure(segment.id, willRetry: delay != nil)
      onChange(.failed(segment.id, segment.talkID))
      return true
    }
  }

  private func transcribe(_ segment: Segment) async throws -> String {
    guard let talk = try await talks.find(segment.talkID),
      let session = try await sessions.find(talk.sessionID)
    else { throw RepositoryError.notFound }
    let samples = try store.read(session.audioFile, range: segment.range)
    let text = try await transcriber.transcribe(samples, language: talk.language)
    return text.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private func setUnavailable(_ unavailable: Bool) {
    guard isUnavailable != unavailable else { return }
    isUnavailable = unavailable
    onChange(.unavailable(unavailable))
  }
}
