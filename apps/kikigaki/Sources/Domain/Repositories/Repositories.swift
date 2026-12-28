import Foundation

public enum RepositoryError: Error, Equatable {
  case notFound
  /// 原文はすでに保存されている。上書きしない。
  case originalAlreadySaved
  /// 保存されている値を読み取れない。
  case corrupted(String)
}

public protocol SessionRepository: Sendable {
  func create(startedAt: Date, microphone: String, audioFile: String) async throws -> Session
  func end(_ id: Session.ID, at date: Date) async throws
  func find(_ id: Session.ID) async throws -> Session?
  func all() async throws -> [Session]
}

public protocol TalkRepository: Sendable {
  func create(
    sessionID: Session.ID, name: String, language: SpeechLanguage,
    start: AudioPosition, startedAt: Date
  ) async throws -> Talk
  /// 講演を終え、ノート作成を順番待ちにする。
  func end(_ id: Talk.ID, at position: AudioPosition) async throws
  func rename(_ id: Talk.ID, name: String, language: SpeechLanguage) async throws
  func find(_ id: Talk.ID) async throws -> Talk?
  /// 新しい順。
  func all() async throws -> [Talk]
}

public protocol SegmentRepository: Sendable {
  func append(talkID: Talk.ID, range: AudioRange, startedAt: Date) async throws -> Segment
  /// 古い順に1件取り出し、「処理中」にする。`excluding` はやり直しを待っているもの。
  func claimNext(excluding: Set<Segment.ID>) async throws -> Segment?
  /// 原文を保存して「完了」にする。原文がすでにあれば失敗する。
  func complete(_ id: Segment.ID, text: String) async throws
  /// 失敗を1回数え、「順番待ち」か「失敗」にする。
  func recordFailure(_ id: Segment.ID, willRetry: Bool) async throws
  /// 失敗に数えず、「処理中」を「順番待ち」に戻す。
  func release(_ id: Segment.ID) async throws
  /// 「失敗」を「順番待ち」に戻す。
  func retryFailed(talkID: Talk.ID) async throws
  /// まだ文字になっていない区間の数。
  func countUnfinished() async throws -> Int
  /// 音声の順。
  func all(talkID: Talk.ID) async throws -> [Segment]
}

public protocol InterruptedWorkRepository: Sendable {
  /// 起動時に「処理中」をすべて「順番待ち」へ戻す。
  func requeueInterrupted() async throws
}

extension SegmentRepository {
  public func claimNext() async throws -> Segment? { try await claimNext(excluding: []) }
}

public protocol PauseRepository: Sendable {
  func begin(sessionID: Session.ID, at position: AudioPosition, date: Date) async throws
  /// まだ再開していない一時停止を終える。
  func end(sessionID: Session.ID, at date: Date) async throws
  func all(sessionID: Session.ID) async throws -> [Pause]
}
