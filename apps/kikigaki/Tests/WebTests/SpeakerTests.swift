import Domain
import Foundation
import HTTPTypes
import TestSupport
import Testing

@testable import Web

@Suite("話者の識別")
struct SpeakerTests {
  private func talk(_ client: Client) async throws -> [String: Any]? {
    let detail = try await client.send(.get, "/api/talks/1").json as? [String: Any]
    return detail?["talk"] as? [String: Any]
  }

  private func names(_ client: Client) async throws -> [String] {
    (try await talk(client)?["speakers"] as? [[String: Any]] ?? [])
      .compactMap { $0["displayName"] as? String }
  }

  private func isNoteDone(_ fixture: WebFixture) async throws -> Bool {
    try await eventually { try await fixture.database.talks.find(1)?.noteStatus == .done }
  }

  /// 2つの区間がある講演を録音して止める。
  private func record(_ fixture: WebFixture, _ client: Client) async throws {
    _ = try await client.send(.post, "/api/record/start", Client.startBody)
    fixture.play(Sound.voice(8) + Sound.silence(1) + Sound.voice(8))
    _ = try await client.send(.post, "/api/record/stop")
  }

  @Test("録音中は判定せず、終わると話者が付き、ノートと質問に名前が入る")
  func namesReachNote() async throws {
    let fixture = try WebFixture()
    try await fixture.run { client async throws -> Void in
      _ = try await client.send(.post, "/api/record/start", Client.startBody)
      fixture.play(Sound.voice(8) + Sound.silence(1) + Sound.voice(8))
      #expect(
        try await eventually {
          try await fixture.database.segments.all(talkID: 1).first?.text != nil
        })
      #expect(fixture.diarizer.count.current == 0)
      _ = try await client.send(.post, "/api/record/stop")
      #expect(try await isNoteDone(fixture))
      #expect(fixture.diarizer.count.current == 1)
      #expect(try await names(client) == ["話者1", "話者2"])
      #expect(
        fixture.model.requests.current.contains {
          $0.schema == nil && $0.input.contains("] 話者1: Hello")
            && $0.input.contains("] 話者2: Hello")
        })
      #expect(try await talk(client)?["isNoteOutdated"] as? Bool == false)

      let path = "/api/talks/1/speakers/2"
      let cursor = await fixture.service.cursor
      #expect(
        try await client.send(.patch, path, #"{"name":" 山田 <b> "}"#).status == .noContent)
      let updates = try #require(try await fixture.service.updates(after: cursor))
      #expect(updates.speakers[1]?.map(\.displayName) == ["話者1", "山田 <b>"])
      #expect(try await talk(client)?["isNoteOutdated"] as? Bool == true)

      fixture.model.requests.withLock { $0 = [] }
      _ = try await client.send(.post, "/api/talks/1/questions", #"{"text":"誰が話した?"}"#)
      #expect(
        try await eventually {
          try await fixture.database.questions.all(talkID: 1).first?.status == .done
        })
      // 名前の中の記号で、入力の区切りを閉じられない
      #expect(fixture.model.requests.current.last?.input.contains("] 山田 ＜b＞: Hello") == true)

      _ = try await client.send(.post, "/api/talks/1/retry", #"{"remake":true}"#)
      #expect(
        try await eventually {
          let talk = try await fixture.database.talks.find(1)
          return talk?.noteStatus == .done && talk?.isEditedSinceNote == false
        })
      #expect(fixture.model.requests.current.contains { $0.input.contains("] 山田 ＜b＞: Hello") })

      #expect(try await client.send(.patch, path, #"{"name":""}"#).status == .noContent)
      #expect(try await names(client) == ["話者1", "話者2"])
      let long = String(repeating: "a", count: 51)
      #expect(
        try await client.send(.patch, path, #"{"name":"\#(long)"}"#).status == .badRequest)
      #expect(
        try await client.send(.patch, "/api/talks/1/speakers/9", #"{"name":"a"}"#).status
          == .notFound)
      #expect(try await client.send(.post, "/api/talks/1/speakers").status == .conflict)
      #expect(try await client.send(.post, "/api/talks/9/speakers").status == .notFound)
    }
  }

  @Test("モデルが無くても話者なしでノートができ、後から付けられる")
  func failure() async throws {
    let fixture = try WebFixture()
    fixture.diarizer.error.withLock { $0 = .unavailable("モデルなし") }
    try await fixture.run { client async throws -> Void in
      try await record(fixture, client)
      #expect(try await isNoteDone(fixture))
      #expect(try await talk(client)?["speakerStatus"] as? String == "failed")
      #expect(!fixture.model.requests.current.contains { $0.input.contains("話者1") })
      fixture.diarizer.error.withLock { $0 = nil }
      #expect(try await client.send(.post, "/api/talks/1/speakers").status == .noContent)
      #expect(try await eventually { try await names(client) == ["話者1", "話者2"] })
      // できているノートは自動で作り直さず、入っていないことを知らせる
      #expect(try await talk(client)?["isNoteOutdated"] as? Bool == true)
      #expect(try await talk(client)?["noteStatus"] as? String == "done")
    }
  }

  @Test("判定が終わらない間も、次の録音と文字起こしは進む")
  func doesNotBlockRecording() async throws {
    let fixture = try WebFixture()
    fixture.diarizer.isBlocked.withLock { $0 = true }
    try await fixture.run { client async throws -> Void in
      try await record(fixture, client)
      #expect(try await eventually { fixture.diarizer.count.current == 1 })
      #expect(
        try await client.send(.post, "/api/record/start", Client.startBody).status == .ok)
      fixture.play(Sound.voice(8) + Sound.silence(1))
      #expect(
        try await eventually {
          try await fixture.database.segments.all(talkID: 2).first?.text != nil
        })
      #expect(await fixture.service.recordingState() == .recording)
      #expect(try await fixture.database.talks.find(1)?.noteStatus == .pending)
      fixture.diarizer.isBlocked.withLock { $0 = false }
      #expect(try await isNoteDone(fixture))
    }
  }

  @Test("別のサイトとほかの人からは、名前を変えられない")
  func permissions() async throws {
    let fixture = try WebFixture()
    let login = try #require(HTTPField.Name("Tailscale-User-Login"))
    try await fixture.run { client async throws -> Void in
      _ = try await client.send(.post, "/api/owner")
      for headers: HTTPFields in [
        [login: "other@example.com", .origin: "https://\(WebFixture.host)"],
        [.origin: "https://evil.example"],
      ] {
        #expect(
          try await client.send(
            .patch, "/api/talks/1/speakers/1", #"{"name":"a"}"#, headers: headers
          ).status == .forbidden)
        #expect(
          try await client.send(.post, "/api/talks/1/speakers", headers: headers).status
            == .forbidden)
      }
    }
  }
}
