import Domain
import Foundation
import TestSupport
import Testing

@testable import Application
@testable import Web

@Suite("複数の講演を分ける")
struct DivisionTests {
  /// 4つの文がある音声を、複数の講演が入っているものとして取り込む。
  private func upload(_ client: Client, manyTalks: Bool = true) async throws -> Int64 {
    let samples = (0..<4).flatMap { _ in Sound.voice(6) + Sound.silence(1) }
    let data =
      WAVHeader.make(dataBytes: samples.count * 2)
      + samples.map(\.littleEndian).withUnsafeBytes { Data($0) }
    let result = try await client.upload(
      "/api/import?name=a&language=en&file=a.wav&endedAt=1700000000000&manyTalks=\(manyTalks)",
      data)
    return try #require((result.json as? [String: Any])?["id"] as? Int64)
  }

  private func wait(
    _ fixture: WebFixture, _ id: Int64, until status: DivisionStatus?
  ) async throws {
    #expect(
      try await eventually {
        try await fixture.database.talks.find(id)?.divisionStatus == status
      })
  }

  private func waitForNotes(_ fixture: WebFixture, _ ids: [Int64]) async throws {
    #expect(
      try await eventually {
        for id in ids where try await fixture.database.talks.find(id)?.noteStatus != .done {
          return false
        }
        return true
      })
  }

  private func divide(_ client: Client, _ id: Int64) async throws -> [Int64] {
    let detail = try await client.send(.get, "/api/talks/\(id)").json as? [String: Any]
    let parts = try #require(detail?["divisionParts"] as? [[String: Any]])
    let body = try JSONSerialization.data(
      withJSONObject: [
        "parts": parts.map { ["first": $0["first"], "last": $0["last"], "name": $0["name"]] }
      ])
    let result = try await client.send(
      .put, "/api/talks/\(id)/division", String(decoding: body, as: UTF8.self))
    #expect(result.status == .ok)
    return (result.json as? [[String: Any]] ?? []).compactMap { $0["id"] as? Int64 }
  }

  @Test("取り込むと候補が出て、確かめてから分け、元に戻せる")
  func dividesAndRestores() async throws {
    let fixture = try WebFixture()
    fixture.model.talkLength.withLock { $0 = 2 }
    try await fixture.run { client async throws -> Void in
      let id = try await upload(client)
      try await wait(fixture, id, until: .done)
      let detail = try await fixture.service.talk(id)
      let count = detail.segments.count
      #expect(count >= 3)
      #expect(detail.divisionParts.count == (count + 1) / 2)
      #expect(detail.divisionParts.first?.name == "1つ目の講演（講演者）")
      #expect(detail.talk.noteStatus == .pending && detail.note == nil)

      // 分け方を決めるまで進まないので、残り時間は言わない
      #expect(
        try await eventually { await fixture.service.live().remaining.isEmpty })
      let cursor = await fixture.service.cursor
      let made = try await divide(client, id)
      #expect(made.count == detail.divisionParts.count)
      let updates = try #require(try await fixture.service.updates(after: cursor))
      #expect(Set(updates.talks.map(\.id)).isSuperset(of: made + [id]))
      // 分けた講演の画面から、元の録音と隣の講演へ移れる
      let part = try await client.send(.get, "/api/talks/\(made[1])").json as? [String: Any]
      #expect((part?["origin"] as? [String: Any])?["id"] as? Int64 == id)
      #expect((part?["siblings"] as? [[String: Any]])?.compactMap { $0["id"] as? Int64 } == made)
      let whole = try await fixture.service.talk(id)
      #expect(whole.origin == nil && whole.siblings.isEmpty)
      try await waitForNotes(fixture, made)
      #expect(try await fixture.database.talks.find(id)?.noteStatus == .pending)
      // 元の録音は順番を待っているように見えるが、残っている処理には数えない
      #expect(try await eventually { try await fixture.database.talks.unfinished().isEmpty })
      // 元の録音では、ノートを作り直せない
      #expect(
        try await client.send(.post, "/api/talks/\(id)/retry", #"{"remake":true}"#).status
          == .conflict)
      #expect(
        try await client.send(.put, "/api/talks/\(id)/division", #"{"parts":[]}"#).status
          == .conflict)

      #expect(try await client.send(.post, "/api/talks/\(id)/division/undo").status == .noContent)
      #expect(try await fixture.database.talks.all().map(\.id) == [id])
      let restored = try await fixture.service.talk(id)
      #expect(restored.talk.divisionStatus == .done)
      #expect(restored.divisionParts.map(\.first) == detail.divisionParts.map(\.first))
      #expect(restored.divisionParts.map(\.name) == detail.divisionParts.map(\.name))
      // 本人が確かめた後なので、迷いの印は残さない
      #expect(restored.divisionParts.allSatisfy { $0.isSure })
      #expect(restored.segments.map(\.text) == detail.segments.map(\.text))

      #expect(try await client.send(.delete, "/api/talks/\(id)/division").status == .noContent)
      try await waitForNotes(fixture, [id])
    }
  }

  @Test("1つの講演しか無ければ、確かめるのを待たずにノートを作る")
  func skipsSingleTalk() async throws {
    let fixture = try WebFixture()
    try await fixture.run { client async throws -> Void in
      let id = try await upload(client)
      try await waitForNotes(fixture, [id])
      #expect(try await fixture.database.talks.find(id)?.divisionStatus == nil)
      // ノートのある講演で頼んだときは、見つからなかったことを伝える
      #expect(try await client.send(.post, "/api/talks/\(id)/division").status == .noContent)
      try await wait(fixture, id, until: .done)
      #expect(try await fixture.service.talk(id).note != nil)
    }
  }

  @Test("探している途中でやめると、そのままノートに進む")
  func dismissesWhileSearching() async throws {
    let fixture = try WebFixture()
    fixture.model.talkLength.withLock { $0 = 1 }
    fixture.model.isHeld.withLock { $0 = true }
    try await fixture.run { client async throws -> Void in
      let id = try await upload(client)
      try await wait(fixture, id, until: .processing)
      #expect(try await client.send(.delete, "/api/talks/\(id)/division").status == .noContent)
      fixture.model.isHeld.withLock { $0 = false }
      try await waitForNotes(fixture, [id])
      #expect(try await fixture.database.talks.find(id)?.divisionStatus == nil)
    }
  }

  @Test("指定しなければ、区切りを探さない。重なる範囲では分けない")
  func rejects() async throws {
    let fixture = try WebFixture()
    fixture.model.talkLength.withLock { $0 = 1 }
    try await fixture.run { client async throws -> Void in
      let id = try await upload(client, manyTalks: false)
      try await waitForNotes(fixture, [id])
      #expect(!fixture.model.requests.current.contains { $0.schema?.contains("repeated") == true })
      #expect(try await client.send(.post, "/api/talks/999/division").status == .notFound)
      _ = try await client.send(.post, "/api/talks/\(id)/division")
      try await wait(fixture, id, until: .done)
      let ids = try await fixture.database.segments.all(talkID: id).map(\.id)
      let part = #"{"first":\#(ids[0]),"last":\#(ids[1]),"name":""}"#
      let result = try await client.send(
        .put, "/api/talks/\(id)/division", #"{"parts":[\#(part),\#(part)]}"#)
      #expect(result.status == .badRequest)
      #expect(try await fixture.database.talks.all().count == 1)
    }
  }
}
