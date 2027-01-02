import Domain
import Foundation
import HTTPTypes
import TestSupport
import Testing

@testable import Web

@Suite("聞き取りが怪しい所")
struct DoubtTests {
  private let base = "Hello <b>world</b>."

  /// 2つの文がある講演を録り、怪しい所が見つかるまで待つ。
  private func record(_ client: Client, _ fixture: WebFixture) async throws {
    fixture.model.doubts.withLock { $0 = ["world": ["word"], "missing": []] }
    _ = try await client.send(.post, "/api/record/start", Client.startBody)
    fixture.play(Sound.voice(6) + Sound.silence(1) + Sound.voice(6) + Sound.silence(1))
    #expect(try await eventually { try await fixture.database.segments.all(talkID: 1).count == 2 })
    // 録音中は探さない
    #expect(try await fixture.database.talks.find(1)?.doubtStatus == nil)
    _ = try await client.send(.post, "/api/record/stop")
    #expect(
      try await eventually {
        let talk = try await fixture.database.talks.find(1)
        let isTranslated = try await fixture.database.translations.countUnfinished() == 0
        return talk?.doubtStatus == .done && talk?.noteStatus == .done && isTranslated
      })
  }

  private func detail(
    _ client: Client
  ) async throws -> (talk: [String: Any], segments: [[String: Any]]) {
    let json = try await client.send(.get, "/api/talks/1").json as? [String: Any]
    return (
      json?["talk"] as? [String: Any] ?? [:], json?["segments"] as? [[String: Any]] ?? []
    )
  }

  private func change(
    _ client: Client, talk: Int = 1, edits: [[String: Any]] = [], checked: [Int64] = [],
    reopened: [Int64] = []
  ) async throws -> HTTPResponse.Status {
    let body = try JSONSerialization.data(
      withJSONObject: ["edits": edits, "checked": checked, "reopened": reopened])
    return try await client.send(
      .patch, "/api/talks/\(talk)/segments", String(decoding: body, as: UTF8.self)
    ).status
  }

  @Test("講演の後に見つけ、まとめて直し、まとめて元に戻せる")
  func fixesTogether() async throws {
    let fixture = try WebFixture()
    try await fixture.run { client async throws -> Void in
      try await record(client, fixture)
      let before = try await detail(client)
      #expect(before.talk["doubtStatus"] as? String == "done")
      let doubts = before.segments.compactMap { ($0["doubts"] as? [[String: Any]])?.first }
      #expect(doubts.count == 2)
      #expect(doubts.first?["phrase"] as? String == "world")
      #expect(doubts.first?["candidates"] as? [String] == ["word"])
      #expect(doubts.first?["isChecked"] as? Bool == false)
      let ids = doubts.compactMap { $0["id"] as? Int64 }
      let segmentIDs = before.segments.compactMap { $0["id"] as? Int64 }
      let fixed = "Hello <b>word</b>."

      let cursor = await fixture.service.cursor
      let edits = segmentIDs.map { ["id": $0, "text": fixed, "base": base] as [String: Any] }
      #expect(try await change(client, edits: edits, checked: ids) == .noContent)
      let updates = try #require(try await fixture.service.updates(after: cursor))
      #expect(updates.segments.map(\.currentText) == [fixed, fixed])
      #expect(updates.doubts.values.flatMap { $0 }.allSatisfy { $0.isChecked })
      let after = try await detail(client)
      #expect(after.talk["isNoteOutdated"] as? Bool == true)
      #expect(after.segments.map { $0["original"] as? String } == [base, base])
      #expect(
        try await eventually { try await fixture.database.translations.countUnfinished() == 0 })

      let undo = segmentIDs.map { ["id": $0, "base": fixed] as [String: Any] }
      #expect(try await change(client, edits: undo, reopened: ids) == .noContent)
      #expect(
        try await fixture.database.segments.all(talkID: 1).allSatisfy { $0.editedText == nil })
      #expect(try await fixture.database.doubts.all(talkID: 1).allSatisfy { !$0.isChecked })
    }
  }

  @Test("1つでも変えられなければ、文も印も変えない")
  func changesNothingOnConflict() async throws {
    let fixture = try WebFixture()
    try await fixture.run { client async throws -> Void in
      try await record(client, fixture)
      let doubt = try #require(try await fixture.database.doubts.all(talkID: 1).first)
      let first: [String: Any] = ["id": 1, "text": "Fixed", "base": base]
      #expect(
        try await change(
          client, edits: [first, ["id": 2, "text": "Fixed", "base": "old"]], checked: [doubt.id])
          == .conflict)
      #expect(try await change(client, edits: [first], checked: [999]) == .notFound)
      #expect(try await change(client, talk: 2, edits: [first]) == .notFound)
      #expect(
        try await change(client, edits: [["id": 1, "text": " ", "base": base]]) == .badRequest)
      #expect(
        try await fixture.database.segments.all(talkID: 1).allSatisfy { $0.editedText == nil })
      #expect(try await fixture.database.doubts.all(talkID: 1).allSatisfy { !$0.isChecked })
    }
  }

  @Test("もう一度探しても、確かめた印は残る。無い講演は探せない")
  func findsAgain() async throws {
    let fixture = try WebFixture()
    try await fixture.run { client async throws -> Void in
      try await record(client, fixture)
      let ids = try await fixture.database.doubts.all(talkID: 1).map(\.id)
      #expect(try await change(client, checked: ids) == .noContent)
      #expect(try await client.send(.post, "/api/talks/1/doubts").status == .noContent)
      #expect(
        try await eventually { try await fixture.database.talks.find(1)?.doubtStatus == .done })
      let doubts = try await fixture.database.doubts.all(talkID: 1)
      #expect(doubts.map(\.id) == ids)
      #expect(doubts.allSatisfy { $0.isChecked })
      #expect(try await client.send(.post, "/api/talks/9/doubts").status == .notFound)
    }
  }

  @Test("確実なものは自動で直してからノートを作り、後から戻せる")
  func fixesAutomatically() async throws {
    let fixture = try WebFixture()
    fixture.model.sureDoubts.withLock { $0 = ["world"] }
    try await fixture.run { client async throws -> Void in
      try await record(client, fixture)
      let fixed = "Hello <b>word</b>."
      let after = try await detail(client)
      #expect(after.segments.map { $0["text"] as? String } == [fixed, fixed])
      #expect(after.segments.map { $0["original"] as? String } == [base, base])
      // 直した後の文からノートを作るので、作り直しは要らない
      #expect(after.talk["isNoteOutdated"] as? Bool == false)
      let doubts = after.segments.compactMap { ($0["doubts"] as? [[String: Any]])?.first }
      #expect(doubts.allSatisfy { $0["isAutomatic"] as? Bool == true })
      let id = try #require(doubts.first?["id"] as? Int64)

      let undo = try await client.send(
        .post, "/api/talks/1/doubts/undo", #"{"ids":[\#(id),999]}"#)
      #expect((undo.json as? [String: Any])?["undone"] as? Int == 1)
      let restored = try await detail(client)
      #expect(restored.segments.map { $0["text"] as? String } == [base, fixed])
      #expect(
        try await client.send(.post, "/api/talks/9/doubts/undo", #"{"ids":[1]}"#).status
          == .notFound)
      #expect(
        try await eventually { try await fixture.database.translations.countUnfinished() == 0 })
    }
  }
}
