import Domain
import Foundation
import TestSupport
import Testing

@testable import Web

@Suite("文を分けて話者を付け直す")
struct SplitTests {
  private func segments(_ client: Client) async throws -> [[String: Any]] {
    let detail = try await client.send(.get, "/api/talks/1").json as? [String: Any]
    return detail?["segments"] as? [[String: Any]] ?? []
  }

  @Test("声の切れ目を調べて分け、後ろだけを新しい話者にし、1つに戻せる")
  func flow() async throws {
    let fixture = try WebFixture()
    try await fixture.run { client async throws -> Void in
      _ = try await client.send(.post, "/api/record/start", Client.startBody)
      fixture.play(Sound.voice(8) + Sound.silence(1) + Sound.voice(8))
      _ = try await client.send(.post, "/api/record/stop")
      #expect(
        try await eventually { try await fixture.database.talks.find(1)?.noteStatus == .done })
      let before = try await segments(client)
      let id = try #require(before.first?["id"] as? Int)
      #expect(before.first?["whole"] == nil)

      let quiet = try await client.send(.get, "/api/segments/\(id)/quiet?at=4").json
      let at = try #require((quiet as? [String: Any])?["at"] as? Double)
      #expect((0.2...8).contains(at))
      #expect(try await client.send(.get, "/api/segments/\(id)/quiet?at=x").status == .badRequest)

      let base = "Hello <b>world</b>."
      let path = "/api/segments/\(id)/split"
      #expect(
        try await client.send(.post, path, #"{"first":"Hello","base":"old","at":4}"#).status
          == .conflict)
      let made = try await client.send(
        .post, path, #"{"first":"Hello","base":"\#(base)","at":\#(at)}"#)
      let second = try #require((made.json as? [String: Any])?["id"] as? Int)
      var now = try await segments(client)
      #expect(now.map { $0["id"] as? Int }.prefix(2) == [id, second])
      #expect(now.map { $0["text"] as? String }.prefix(2) == ["Hello", "<b>world</b>."])
      #expect(now[0]["whole"] as? Double == now[1]["whole"] as? Double)

      let speaker = "/api/talks/1/segments/speaker"
      #expect(
        try await client.send(.put, speaker, #"{"segmentIds":[\#(second)],"name":" "}"#).status
          == .badRequest)
      #expect(
        try await client.send(.put, speaker, #"{"segmentIds":[\#(second)],"name":"司会"}"#).status
          == .noContent)
      let detail = try await client.send(.get, "/api/talks/1").json as? [String: Any]
      let talk = detail?["talk"] as? [String: Any]
      let names = (talk?["speakers"] as? [[String: Any]])?.map { $0["displayName"] as? String }
      #expect(names?.last == "司会" && talk?["isNoteOutdated"] as? Bool == true)

      #expect(
        try await client.send(.patch, "/api/segments/\(second)/start", #"{"at":3}"#).status
          == .noContent)
      now = try await segments(client)
      #expect(now[1]["position"] as? Double == 3)

      let cursor = await fixture.service.cursor
      #expect(try await client.send(.post, "/api/segments/\(second)/join").status == .noContent)
      let updates = try #require(try await fixture.service.updates(after: cursor))
      // ほかの画面でも、無くなった文を消せる
      #expect(updates.removedSegments == [Int64(second)])
      #expect(try await segments(client).count == before.count)
      #expect(try await client.send(.post, "/api/segments/\(second)/join").status == .notFound)
    }
  }
}
