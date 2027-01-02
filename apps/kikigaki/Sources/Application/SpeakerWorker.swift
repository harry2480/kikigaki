import Domain
import Foundation

/// 終わった講演の話者を、古い順に1つずつ判定する。録音を待たせず、失敗してもノートを止めない。
public actor SpeakerWorker {
  private let speakers: any SpeakerRepository
  private let segments: any SegmentRepository
  private let sessions: any SessionRepository
  private let store: any AudioFileStore
  private let diarizer: any SpeakerDiarizer
  private let log: any ActivityLog
  private let now: @Sendable () -> Date
  private let clock: WorkClock
  /// 判定を始めたときと、終わったときに呼ぶ。
  private let onChange: @Sendable (Talk.ID) -> Void

  private var isSuspended = false
  private let loop = WorkLoop()
  private let running = RunningWork()

  public init(
    speakers: any SpeakerRepository, segments: any SegmentRepository,
    sessions: any SessionRepository, store: any AudioFileStore, diarizer: any SpeakerDiarizer,
    log: any ActivityLog, now: @escaping @Sendable () -> Date = { Date() },
    clock: WorkClock = .init(),
    onChange: @escaping @Sendable (Talk.ID) -> Void = { _ in }
  ) {
    self.speakers = speakers
    self.segments = segments
    self.sessions = sessions
    self.store = store
    self.diarizer = diarizer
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

  /// 消した講演の仕事を、途中でもやめる。
  public nonisolated func discard(_ ids: Set<Talk.ID>) { running.discard(ids) }

  public func run() async {
    await loop.run { await processAll() }
  }

  func processAll() async {
    while !Task.isCancelled, !isSuspended, await processNext() {}
  }

  private func processNext() async -> Bool {
    guard let talk = try? await speakers.claimNext() else { return false }
    return await running.run(talk.id) { await self.process(talk) }
  }

  private func process(_ talk: Talk) async -> Bool {
    var isDone = false
    clock.start(.speakers, talk, at: now())
    onChange(talk.id)
    defer {
      clock.stop(.speakers, isDone: isDone, at: now())
      onChange(talk.id)
    }
    let startedAt = now()
    do {
      let numbers = SpeakerRules.assign(
        try await segments.all(talkID: talk.id), try await turns(of: talk))
      try await speakers.complete(talkID: talk.id, numbers: numbers)
      let seconds = Int(now().timeIntervalSince(startedAt))
      log.record("話者を判定: 講演\(talk.id)、\(Set(numbers.values).count)人、\(seconds)秒")
      isDone = true
      return true
    } catch  where running.isDiscarded(talk.id) {
      return true
    } catch  where Task.isCancelled || error is CancellationError {
      // アプリの終了。次の起動でやり直す
      try? await speakers.setStatus(.pending, talkID: talk.id)
      return false
    } catch {
      try? await speakers.setStatus(.failed, talkID: talk.id)
      let reason = (error as? SpeakerDiarizerError).map { "\($0)" } ?? "\(type(of: error))"
      log.record("話者の判定に失敗: 講演\(talk.id)、\(reason)")
      return true
    }
  }

  private func turns(of talk: Talk) async throws -> [SpeakerTurn] {
    guard let session = try await sessions.find(talk.sessionID) else {
      throw RepositoryError.notFound
    }
    guard let end = talk.end, let range = AudioRange(start: talk.start, end: end) else {
      return []
    }
    let store = store
    return try await diarizer.turns(in: range) { try store.read(session.audioFile, range: $0) }
  }
}
