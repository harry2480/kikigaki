import Domain
import Foundation
import Infrastructure
import TestSupport
import Testing

@testable import Application
@testable import Web

@Suite("取り込み済みの音に気づく")
struct KnownSourceTests {
  private let key = String(repeating: "a", count: 64)
  private let link = "https://youtu.be/abcDEF_-123"

  private func sound(_ seconds: Double = 3) -> Data {
    let samples = Sound.voice(6) + Sound.silence(1) + Sound.voice(seconds)
    return WAVHeader.make(dataBytes: samples.count * 2)
      + samples.map(\.littleEndian).withUnsafeBytes { Data($0) }
  }

  private func upload(
    _ client: Client, _ data: Data, key: String? = nil, again: Bool = false
  ) async throws -> (status: Int, json: [String: Any]?) {
    let result = try await client.upload(
      "/api/import?name=a&language=en&file=a.wav&endedAt=1700000000000&again=\(again)"
        + (key.map { "&key=\($0)" } ?? ""), data)
    return (result.status.code, result.json as? [String: Any])
  }

  private func known(_ client: Client, _ key: String) async throws -> [String: Any]? {
    let result = try await client.send(.post, "/api/import/known", #"{"key":"\#(key)"}"#)
    return (result.json as? [String: Any])?["known"] as? [String: Any]
  }

  private func audioFiles(_ fixture: WebFixture) throws -> [String] {
    try FileManager.default.contentsOfDirectory(
      atPath: fixture.directory.url.appendingPathComponent("audio").path
    ).filter { $0.hasSuffix(".wav") }
  }

  @Test("同じファイルも、名前や形式を変えた同じ音も、文字にする前に断る。選べば取り込む")
  func files() async throws {
    let fixture = try WebFixture()
    try await fixture.run { client async throws -> Void in
      #expect(try await known(client, key) == nil)
      let first = try await upload(client, sound(), key: key)
      #expect(first.status == 200)
      let id = try #require(first.json?["id"] as? Int64)
      let found = try await known(client, key)
      #expect(found?["name"] as? String == "a")
      #expect(found?["talkId"] as? Int64 == id)
      #expect(found?["addedAt"] != nil)

      // ファイルの見分けが違っても、変えた後の音で気づく
      let other = String(repeating: "b", count: 64)
      let refused = try await upload(client, sound(), key: other)
      #expect(refused.status == 409)
      #expect((refused.json?["known"] as? [String: Any])?["talkId"] as? Int64 == id)
      #expect(try await fixture.database.talks.all().count == 1)
      #expect(try await fixture.database.imports.all().isEmpty)
      #expect(try audioFiles(fixture).count == 1)
      // 次からは、送る前に気づける
      #expect(try await known(client, other)?["talkId"] as? Int64 == id)

      #expect(try await upload(client, sound(4), key: nil).status == 200)
      #expect(try await upload(client, sound(), key: key, again: true).status == 200)
      #expect(try await fixture.database.talks.all().count == 3)
      #expect(try await client.send(.post, "/api/import/known", #"{"key":"x"}"#).status.code == 400)
    }
  }

  @Test("講演を消した後でも、取り込んだことを覚えている")
  func remembersDeleted() async throws {
    let fixture = try WebFixture()
    try await fixture.run { client async throws -> Void in
      let id = try #require(try await upload(client, sound(), key: key).json?["id"] as? Int64)
      let body = #"{"talkIds":[\#(id)]}"#
      #expect(try await client.send(.post, "/api/talks/delete", body).status.code < 300)
      let found = try await known(client, key)
      #expect(found?["name"] as? String == "a")
      #expect(found?["talkId"] == nil)
      #expect(try await upload(client, sound()).status == 409)
    }
  }

  @Test("同じ動画は、受け取る前に断る。選べば受け取る")
  func videos() async throws {
    let fixture = try WebFixture()
    let file = fixture.directory.url.appendingPathComponent("sound.wav")
    try sound().write(to: file)
    fixture.videoSite.file.withLock { $0 = file }
    try await fixture.run { client async throws -> Void in
      @Sendable func open(_ again: Bool) async throws -> Int {
        let body = #"{"url":"\#(link)","name":"","language":"en","again":\#(again)}"#
        return try await client.send(.post, "/api/videos", body).status.code
      }
      @Sendable func count(_ count: Int) async throws -> Bool {
        try await eventually {
          let state = try await client.send(.get, "/api/state").json as? [String: Any]
          let live = state?["live"] as? [String: Any]
          return try await fixture.database.talks.all().count == count
            && (live?["imports"] as? [[String: Any]])?.first?["talkId"] != nil
        }
      }
      #expect(try await open(false) == 200)
      #expect(try await count(1))
      let info = try await client.send(.post, "/api/videos/info", #"{"url":"\#(link)"}"#)
      let found = (info.json as? [String: Any])?["known"] as? [String: Any]
      #expect(found?["name"] as? String == "公開の講演")
      #expect(try await open(false) == 409)
      #expect(try await open(true) == 200)
      #expect(try await count(2))
    }
  }

  @Test("この仕組みより前の録音も、起動したときに覚える")
  func remembersOldRecordings() async throws {
    let fixture = try WebFixture()
    let database = fixture.database
    let audio = fixture.directory.url.appendingPathComponent("audio")
    try FileManager.default.createDirectory(at: audio, withIntermediateDirectories: true)
    try sound().write(to: audio.appendingPathComponent("old.wav"))
    let startedAt = Date(timeIntervalSince1970: 1_700_000_000)
    let session = try await database.sessions.create(
      startedAt: startedAt, microphone: "マイク", audioFile: "old.wav")
    let talk = try await database.talks.create(
      sessionID: session.id, name: "前の講演", language: .english, start: .zero, startedAt: startedAt)
    try await database.talks.end(talk.id, at: .init(seconds: 10))
    try await database.sessions.end(session.id, at: startedAt.addingTimeInterval(10))
    try await fixture.run { client async throws -> Void in
      #expect(try await eventually { try await database.imports.unknownSessions().isEmpty })
      let refused = try await upload(client, sound())
      #expect(refused.status == 409)
      let found = refused.json?["known"] as? [String: Any]
      #expect(found?["talkId"] as? Int64 == talk.id)
      #expect(found?["name"] as? String == "前の講演")
      #expect(found?["addedAt"] == nil)
    }
  }
}
