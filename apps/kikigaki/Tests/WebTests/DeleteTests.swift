import Domain
import Foundation
import Infrastructure
import TestSupport
import Testing

@testable import Application
@testable import Web

@Suite("講演の削除")
struct DeleteTests {
  private let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3, 4])

  /// 10秒の音を取り込み、ノートまで作った講演。
  private func importTalk(_ client: Client, _ fixture: WebFixture, _ endedAt: Int = 1_700_000_000)
    async throws -> Int64
  {
    let samples = Sound.voice(6) + Sound.silence(1) + Sound.voice(3)
    let data =
      WAVHeader.make(dataBytes: samples.count * 2)
      + samples.map(\.littleEndian).withUnsafeBytes { Data($0) }
    let result = try await client.upload(
      "/api/import?name=a&language=en&file=a.wav&endedAt=\(endedAt)000", data)
    let id = try #require((result.json as? [String: Any])?["id"] as? Int64)
    try await finish(id, fixture)
    return id
  }

  private func finish(_ id: Int64, _ fixture: WebFixture) async throws {
    let isDone = try await eventually {
      let translations = try await fixture.database.translations.all(talkID: id)
      return try await fixture.database.talks.find(id)?.noteStatus == .done
        && !translations.isEmpty && translations.allSatisfy { $0.status == .done }
    }
    #expect(isDone)
  }

  private func delete(_ client: Client, _ ids: [Int64]) async throws -> Int {
    try await client.send(.post, "/api/talks/delete", #"{"talkIds":\#(ids)}"#).status.code
  }

  private func files(_ fixture: WebFixture, _ folder: String) throws -> [String] {
    try FileManager.default.contentsOfDirectory(
      atPath: fixture.directory.url.appendingPathComponent(folder).path
    ).filter { !$0.hasPrefix(".") }
  }

  private func recover(_ fixture: WebFixture) async throws {
    let database = fixture.database
    try await RecordingRecovery(
      store: try WAVFileStore(directory: fixture.directory.url.appendingPathComponent("audio")),
      repositories: .init(
        sessions: database.sessions, talks: database.talks, segments: database.segments,
        pauses: database.pauses),
      interruptedWork: database.interruptedWork, makeDetector: { throw CancellationError() }
    ).run()
  }

  @Test("選んだ講演だけを、記録とファイルごと消す。起動し直しても戻らない")
  func deletesSeveral() async throws {
    let fixture = try WebFixture()
    try await fixture.run { client async throws -> Void in
      let first = try await importTalk(client, fixture)
      let second = try await importTalk(client, fixture, 1_700_100_000)
      let kept = try await importTalk(client, fixture, 1_700_200_000)
      _ = try await client.upload("/api/talks/\(first)/photos?takenAt=1699999995000", png)
      _ = try await client.send(.post, "/api/talks/\(first)/questions", #"{"text":"要点は?"}"#)
      let isAnswered = try await eventually {
        try await fixture.database.questions.all(talkID: first).first?.status == .done
      }
      #expect(isAnswered)
      #expect(try files(fixture, "photos").count == 1)
      let cursor = await fixture.service.cursor

      // すでに無い講演が混ざっていてもよい
      #expect(try await delete(client, [first, second, 999]) == 204)
      #expect(try await fixture.database.talks.all().map(\.id) == [kept])
      #expect(try await fixture.database.sessions.all().count == 1)
      #expect(try await fixture.database.segments.all(talkID: first).isEmpty)
      #expect(try files(fixture, "audio").count == 1)
      #expect(try files(fixture, "notes").count == 1)
      #expect(try files(fixture, "photos").isEmpty)
      let updates = try #require(try await fixture.service.updates(after: cursor))
      #expect(Set(updates.removedTalks).isSuperset(of: [first, second]))
      #expect(try await client.send(.get, "/api/talks/\(first)").status == .notFound)
      #expect(try await client.send(.get, "/api/talks/\(kept)").status == .ok)

      try await recover(fixture)
      #expect(try await fixture.database.talks.all().map(\.id) == [kept])
    }
  }

  @Test("同じ録音の講演が残っている間は、音声と、残る講演の写真を消さない")
  func keepsSharedAudio() async throws {
    let fixture = try WebFixture()
    try await fixture.run { client async throws -> Void in
      let id = try await importTalk(client, fixture)
      let segments = try await fixture.database.segments.all(talkID: id)
      let last = try #require(segments.last)
      let split = try await client.send(
        .post, "/api/talks/\(id)/split", #"{"segmentId":\#(last.id)}"#)
      let later = try #require((split.json as? [String: Any])?["id"] as? Int64)
      try await finish(id, fixture)
      try await finish(later, fixture)
      for takenAt in ["1699999991000", "1699999999000"] {
        _ = try await client.upload("/api/talks/\(id)/photos?takenAt=\(takenAt)", png)
      }
      _ = try await client.upload("/api/talks/\(later)/photos?takenAt=1699999999000", png)
      let photos = try files(fixture, "photos").count

      #expect(try await delete(client, [id]) == 204)
      #expect(try files(fixture, "audio").count == 1)
      let remaining = try files(fixture, "photos").count
      #expect(remaining > 0 && remaining < photos)
      let detail = try await fixture.service.talk(later)
      #expect(detail.note != nil)
      #expect(detail.segments.map(\.id) == [last.id])

      #expect(try await delete(client, [later]) == 204)
      #expect(try files(fixture, "audio").isEmpty)
      #expect(try files(fixture, "photos").isEmpty)
      #expect(try await fixture.database.sessions.all().isEmpty)
    }
  }

  @Test("処理の途中の講演が1つでもあるか、ファイルを片付けられなければ、何も消さない")
  func refuses() async throws {
    let fixture = try WebFixture()
    try await fixture.run { client async throws -> Void in
      let first = try await importTalk(client, fixture)
      let second = try await importTalk(client, fixture, 1_700_100_000)
      #expect(try await delete(client, []) == 400)

      try await fixture.database.notes.setStatus(.processing, talkID: second)
      #expect(try await delete(client, [first, second]) == 409)
      try await fixture.database.notes.setStatus(.done, talkID: second)
      #expect(fixture.trashed.current.isEmpty)

      fixture.isTrashFailing.withLock { $0 = true }
      #expect(try await delete(client, [first]) >= 400)
      #expect(try await fixture.database.talks.all().count == 2)
      #expect(try await fixture.database.segments.all(talkID: first).count == 2)
      #expect(try files(fixture, "audio").count == 2)
      // もう一度押せば、残りも消せる
      fixture.isTrashFailing.withLock { $0 = false }
      #expect(try await delete(client, [first]) == 204)

      _ = try await client.send(.post, "/api/record/start", Client.startBody)
      #expect(try await delete(client, [second]) == 409)
      #expect(await fixture.service.recordingState() == .recording)
    }
  }

  @Test("作っているまとめに使う講演は消せず、できた後なら消せて、まとめは残る")
  func digest() async throws {
    let fixture = try WebFixture()
    try await fixture.run { client async throws -> Void in
      let ids = [
        try await importTalk(client, fixture),
        try await importTalk(client, fixture, 1_700_100_000),
      ]
      await fixture.service.setSuspended(true)
      let digest = try await fixture.database.digests.create(talkIDs: ids, at: Date())
      #expect(try await delete(client, [ids[0]]) == 409)
      try await fixture.database.digests.complete(digest.id, body: "まとめ")
      #expect(try await delete(client, ids) == 204)
      #expect(try await fixture.database.digests.all().map(\.body) == ["まとめ"])
    }
  }
}
