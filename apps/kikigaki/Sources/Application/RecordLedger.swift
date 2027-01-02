import Domain
import Foundation

/// 録音の記録をDBに書く。
///
/// 1件ずつ順番に書き、失敗したら同じものを書けるまで繰り返す。呼び出し元は待たない。
public final class RecordLedger: Sendable {
  public enum Entry: Sendable {
    case session(
      startedAt: Date, microphone: String, audioFile: String, broadcast: VideoLink? = nil)
    case talk(TalkInfo, start: AudioPosition, startedAt: Date)
    case segment(AudioRange, startedAt: Date)
    case pause(position: AudioPosition, at: Date)
    case resume(at: Date)
    case talkEnd(AudioPosition)
    case sessionEnd(at: Date)
  }

  public struct Repositories: Sendable {
    let sessions: any SessionRepository
    let talks: any TalkRepository
    let segments: any SegmentRepository
    let pauses: any PauseRepository

    public init(
      sessions: any SessionRepository, talks: any TalkRepository,
      segments: any SegmentRepository, pauses: any PauseRepository
    ) {
      self.sessions = sessions
      self.talks = talks
      self.segments = segments
      self.pauses = pauses
    }
  }

  /// 記録できたこと。
  public enum Change: Equatable, Sendable {
    case talkStarted(Talk.ID)
    case segmentAdded(Segment)
    case paused(Session.ID)
    case talkEnded(Talk.ID)
    case sessionEnded(Session.ID)
    /// DBに書けない状態になった、または戻った。
    case failing(Bool)
  }

  private enum Item: Sendable {
    case entry(Entry)
    case barrier(CheckedContinuation<Void, Never>)
  }

  private let input: AsyncStream<Item>.Continuation
  private let worker: Task<Void, Never>

  public init(
    repositories: Repositories,
    sleep: @escaping @Sendable (Double) async -> Void = {
      try? await Task.sleep(for: .seconds($0))
    },
    onChange: @escaping @Sendable (Change) -> Void = { _ in }
  ) {
    let (stream, input) = AsyncStream<Item>.makeStream(bufferingPolicy: .unbounded)
    self.input = input
    worker = Task {
      var writer = LedgerWriter(repositories: repositories, onChange: onChange)
      for await item in stream {
        switch item {
        case .barrier(let continuation): continuation.resume()
        case .entry(let entry): await writer.write(entry, sleep: sleep)
        }
      }
    }
  }

  deinit {
    input.finish()
  }

  public func record(_ entry: Entry) {
    input.yield(.entry(entry))
  }

  /// これまでに渡したものを書き終えるまで待つ。録音の処理からは呼ばない。
  public func flush() async {
    await withCheckedContinuation { continuation in
      if case .terminated = input.yield(.barrier(continuation)) { continuation.resume() }
    }
  }
}

private struct LedgerWriter {
  let repositories: RecordLedger.Repositories
  let onChange: @Sendable (RecordLedger.Change) -> Void
  private var sessionID: Session.ID?
  private var talkID: Talk.ID?

  init(
    repositories: RecordLedger.Repositories,
    onChange: @escaping @Sendable (RecordLedger.Change) -> Void
  ) {
    self.repositories = repositories
    self.onChange = onChange
  }

  mutating func write(
    _ entry: RecordLedger.Entry, sleep: @Sendable (Double) async -> Void
  ) async {
    var failures = 0
    while true {
      do {
        try await write(entry)
        if failures > 0 { onChange(.failing(false)) }
        return
      } catch {
        if failures == 0 { onChange(.failing(true)) }
        failures += 1
        await sleep(min(30, Double(1 << min(failures, 5))))
      }
    }
  }

  private mutating func write(_ entry: RecordLedger.Entry) async throws {
    switch entry {
    case .session(let startedAt, let microphone, let audioFile, let broadcast):
      sessionID = try await repositories.sessions.create(
        startedAt: startedAt, microphone: microphone, audioFile: audioFile, broadcast: broadcast
      ).id
    case .talk(let info, let start, let startedAt):
      guard let sessionID else { return }
      let talk = try await repositories.talks.create(
        sessionID: sessionID, name: info.name, language: info.language,
        start: start, startedAt: startedAt)
      talkID = talk.id
      onChange(.talkStarted(talk.id))
    case .segment(let range, let startedAt):
      guard let talkID else { return }
      onChange(
        .segmentAdded(
          try await repositories.segments.append(
            talkID: talkID, range: range, startedAt: startedAt)))
    case .pause(let position, let date):
      guard let sessionID else { return }
      try await repositories.pauses.begin(sessionID: sessionID, at: position, date: date)
      onChange(.paused(sessionID))
    case .resume(let date):
      guard let sessionID else { return }
      try await repositories.pauses.end(sessionID: sessionID, at: date)
      onChange(.paused(sessionID))
    case .talkEnd(let position):
      guard let talkID else { return }
      try await repositories.talks.end(talkID, at: position)
      onChange(.talkEnded(talkID))
      self.talkID = nil
    case .sessionEnd(let date):
      guard let sessionID else { return }
      try await repositories.sessions.end(sessionID, at: date)
      onChange(.sessionEnded(sessionID))
      self.sessionID = nil
    }
  }
}
