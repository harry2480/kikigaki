import Foundation
import GRDB
import TestSupport
import Testing

@testable import Domain
@testable import Infrastructure

@Suite("SQLiteへの保存")
struct PersistenceTests {
  let directory: TemporaryDirectory
  let database: AppDatabase
  let start = Date(timeIntervalSince1970: 1_800_000_000)

  init() throws {
    directory = try TemporaryDirectory()
    database = try AppDatabase(path: directory.path("data.sqlite"))
  }

  /// アプリを再起動したときと同じように、同じファイルを開き直す。
  func reopen() throws -> AppDatabase { try AppDatabase(path: directory.path("data.sqlite")) }

  func makeTalk() async throws -> Talk {
    let session = try await database.sessions.create(
      startedAt: start, microphone: "内蔵マイク", audioFile: "a.wav")
    return try await database.talks.create(
      sessionID: session.id, name: "基調講演", language: .english, start: .zero, startedAt: start)
  }

  func range(_ start: Double, _ end: Double) throws -> AudioRange {
    try #require(AudioRange(start: .init(seconds: start), end: .init(seconds: end)))
  }

  @Test("録音、講演、区間を保存し、開き直しても読める")
  func roundTrip() async throws {
    let talk = try await makeTalk()
    let segment = try await database.segments.append(
      talkID: talk.id, range: range(1.5, 9), startedAt: start.addingTimeInterval(1.5))
    try await database.talks.end(talk.id, at: .init(seconds: 9))
    try await database.sessions.end(talk.sessionID, at: start.addingTimeInterval(9))

    let reopened = try reopen()
    let session = try #require(try await reopened.sessions.all().first)
    #expect(session.microphone == "内蔵マイク")
    #expect(session.endedAt == start.addingTimeInterval(9))
    let saved = try #require(try await reopened.talks.find(talk.id))
    #expect(saved.name == "基調講演")
    #expect(saved.language == .english)
    #expect(saved.end == AudioPosition(seconds: 9))
    #expect(saved.noteStatus == .pending)
    #expect(try await reopened.segments.all(talkID: talk.id) == [segment])
  }

  @Test("位置と時刻を別に持つ(一時停止でずれても混ざらない)")
  func positionAndTimeAreIndependent() async throws {
    let talk = try await makeTalk()
    let resumedAt = start.addingTimeInterval(600)
    _ = try await database.segments.append(
      talkID: talk.id, range: range(10, 20), startedAt: resumedAt)
    let saved = try #require(try await database.segments.all(talkID: talk.id).first)
    #expect(saved.range.start.seconds == 10)
    #expect(saved.startedAt == resumedAt)
  }

  @Test("古い順に取り出し、同じ区間を二度は渡さない")
  func claimOrder() async throws {
    let talk = try await makeTalk()
    for index in 0..<3 {
      _ = try await database.segments.append(
        talkID: talk.id, range: range(Double(index), Double(index) + 1), startedAt: start)
    }
    let claimed = [
      try await database.segments.claimNext(), try await database.segments.claimNext(),
      try await database.segments.claimNext(), try await database.segments.claimNext(),
    ]
    #expect(claimed.map { $0?.range.start.seconds } == [0, 1, 2, nil])
    #expect(claimed[0]?.status == .processing)
  }

  @Test("状態と失敗の回数を記録する")
  func failure() async throws {
    let talk = try await makeTalk()
    let id = try await database.segments.append(
      talkID: talk.id, range: range(0, 5), startedAt: start
    ).id
    _ = try await database.segments.claimNext()
    try await database.segments.recordFailure(id, willRetry: true)
    #expect(try await database.segments.claimNext()?.failureCount == 1)
    try await database.segments.recordFailure(id, willRetry: false)
    let saved = try await database.segments.all(talkID: talk.id)
    #expect(saved.map(\.status) == [.failed])
    #expect(saved.map(\.failureCount) == [2])
    #expect(try await database.segments.claimNext() == nil)
  }

  @Test("起動時に、処理中だけが順番待ちに戻る")
  func requeue() async throws {
    let talk = try await makeTalk()
    for index in 0..<4 {
      _ = try await database.segments.append(
        talkID: talk.id, range: range(Double(index), Double(index) + 1), startedAt: start)
    }
    let done = try #require(try await database.segments.claimNext())
    try await database.segments.complete(done.id, text: "原文")
    let failed = try #require(try await database.segments.claimNext())
    try await database.segments.recordFailure(failed.id, willRetry: false)
    _ = try await database.segments.claimNext()
    try await database.talks.end(talk.id, at: .init(seconds: 4))
    try await database.writer.write {
      try $0.execute(sql: "UPDATE talks SET noteStatus = 'processing'")
    }

    let reopened = try reopen()
    try await reopened.interruptedWork.requeueInterrupted()
    let saved = try await reopened.segments.all(talkID: talk.id)
    #expect(saved.map(\.status) == [.done, .failed, .pending, .pending])
    #expect(saved[0].text == "原文")
    #expect(try await reopened.talks.find(talk.id)?.noteStatus == .pending)
  }

  @Test("原文は、保存の部品からもSQLからも上書きできない")
  func originalIsKept() async throws {
    let talk = try await makeTalk()
    let id = try await database.segments.append(
      talkID: talk.id, range: range(0, 5), startedAt: start
    ).id
    try await database.segments.complete(id, text: "最初の原文")
    await #expect(throws: RepositoryError.originalAlreadySaved) {
      try await database.segments.complete(id, text: "別の文")
    }
    await #expect(throws: DatabaseError.self) {
      try await database.writer.write { try $0.execute(sql: "UPDATE segments SET text = NULL") }
    }
    #expect(try await database.segments.all(talkID: talk.id).first?.text == "最初の原文")
  }

  @Test("取り込んだ講演の待ちが残っていても、録音中の区間を先に処理する")
  func recordingComesFirst() async throws {
    let imported = try await makeTalk()
    _ = try await database.segments.append(
      talkID: imported.id, range: range(0, 5), startedAt: start)
    try await database.sessions.end(imported.sessionID, at: start)
    let session = try await database.sessions.create(
      startedAt: start, microphone: "m", audioFile: "live.wav")
    let live = try await database.talks.create(
      sessionID: session.id, name: "", language: .auto, start: .zero, startedAt: start)
    _ = try await database.segments.append(talkID: live.id, range: range(0, 5), startedAt: start)
    #expect(try await database.segments.claimNext()?.talkID == live.id)
    #expect(try await database.segments.claimNext()?.talkID == imported.id)
  }

  @Test("無い番号への操作は失敗する")
  func missing() async throws {
    await #expect(throws: RepositoryError.notFound) {
      try await database.segments.complete(99, text: "x")
    }
    await #expect(throws: RepositoryError.notFound) {
      try await database.talks.end(99, at: .zero)
    }
  }
}
