import Domain
import Foundation
import HTTPTypes
import TestSupport
import Testing

@testable import Web

@Suite("文字起こしの編集")
struct EditTests {
  private func segment(_ client: Client, _ index: Int = 0) async throws -> [String: Any]? {
    let detail = try await client.send(.get, "/api/talks/1").json as? [String: Any]
    let segments = detail?["segments"] as? [[String: Any]] ?? []
    return segments.indices.contains(index) ? segments[index] : nil
  }

  private func isNoteOutdated(_ client: Client) async throws -> Bool? {
    let detail = try await client.send(.get, "/api/talks/1").json as? [String: Any]
    return (detail?["talk"] as? [String: Any])?["isNoteOutdated"] as? Bool
  }

  private let base = "Hello <b>world</b>."

  private func body(_ text: String?, base: String) throws -> String {
    var values = ["base": base]
    values["text"] = text
    return String(decoding: try JSONEncoder().encode(values), as: UTF8.self)
  }

  @Test("録音中に直しても、録音と新しい区間は続き、直した文が訳とノートに使われる")
  func whileRecording() async throws {
    let fixture = try WebFixture()
    try await fixture.run { client async throws -> Void in
      _ = try await client.send(.post, "/api/record/start", Client.startBody)
      fixture.play(Sound.voice(6) + Sound.silence(1))
      #expect(try await eventually { try await segment(client)?["text"] != nil })
      // 次の区間の文字起こしが終わらない間も、待たずに直せる
      fixture.transcriber.isBlocked.withLock { $0 = true }
      fixture.play(Sound.voice(6) + Sound.silence(1))
      #expect(try await eventually { fixture.transcriber.count.current == 2 })
      let cursor = await fixture.service.cursor
      #expect(
        try await client.send(.patch, "/api/segments/1", try body("Fixed", base: base)).status
          == .noContent)
      let updates = try #require(try await fixture.service.updates(after: cursor))
      #expect(updates.segments.map(\.currentText) == ["Fixed"])
      #expect(await fixture.service.recordingState() == .recording)
      fixture.transcriber.isBlocked.withLock { $0 = false }
      #expect(try await eventually { try await segment(client, 1)?["text"] as? String == base })
      #expect(try await segment(client)?["text"] as? String == "Fixed")
      #expect(try await segment(client)?["original"] as? String == base)

      _ = try await client.send(.post, "/api/record/stop")
      #expect(
        try await eventually {
          let isTranslated = try await fixture.database.translations.countUnfinished() == 0
          let talk = try await fixture.database.talks.find(1)
          return isTranslated && talk?.noteStatus == .done
        })
      let requests = fixture.model.requests.current
      #expect(requests.contains { $0.schema != nil && $0.input.contains(">Fixed<") })
      #expect(requests.contains { $0.schema == nil && $0.input.contains("] 話者1: Fixed") })
      // 録音中に直した文は、初めからノートに入っている
      #expect(try await isNoteOutdated(client) == false)
      let samples = try await fixture.service.audio(1).range
      #expect(samples.end.seconds - samples.start.seconds == 14)
    }
  }

  @Test("録音後に直すと訳だけを作り直し、質問に使い、ノートは押すまで変えない")
  func afterRecording() async throws {
    let fixture = try WebFixture()
    try await fixture.run { client async throws -> Void in
      _ = try await client.send(.post, "/api/record/start", Client.startBody)
      fixture.play(Sound.voice(6))
      _ = try await client.send(.post, "/api/record/stop")
      func isSettled() async throws -> Bool {
        try await eventually {
          let translation = try await fixture.database.translations.find(segmentIDs: [1]).first
          let talk = try await fixture.database.talks.find(1)
          return translation?.status == .done && talk?.noteStatus == .done
        }
      }
      #expect(try await isSettled())
      let file = try await fixture.database.talks.find(1)?.noteFile
      fixture.model.requests.withLock { $0 = [] }

      let path = "/api/segments/1"
      #expect(try await client.send(.patch, path, try body(" ", base: base)).status == .badRequest)
      #expect(try await client.send(.patch, path, try body("New", base: base)).status == .noContent)
      #expect(try await client.send(.patch, path, try body("Old", base: base)).status == .conflict)
      #expect(try await isSettled())
      #expect(fixture.model.requests.current.map { $0.schema != nil } == [true])
      #expect(fixture.model.requests.current.first?.input.contains(">New<") == true)
      #expect(try await segment(client)?["translation"] as? String != nil)
      #expect(try await isNoteOutdated(client) == true)
      #expect(try await fixture.database.talks.find(1)?.noteFile == file)

      _ = try await client.send(.post, "/api/talks/1/questions", #"{"text":"要点は?"}"#)
      #expect(
        try await eventually {
          try await fixture.database.questions.all(talkID: 1).first?.status == .done
        })
      #expect(fixture.model.requests.current.last?.input.contains("] New") == true)

      _ = try await client.send(.post, "/api/talks/1/retry", #"{"remake":true}"#)
      #expect(
        try await eventually {
          try await fixture.database.talks.find(1).map {
            $0.noteStatus == .done && $0.noteFile != file
          } == true
        })
      #expect(try await isNoteOutdated(client) == false)

      // 機械の文に戻す
      #expect(try await client.send(.patch, path, try body(nil, base: "New")).status == .noContent)
      #expect(try await segment(client)?["text"] as? String == base)
      #expect(try await segment(client)?["original"] == nil)
    }
  }

  @Test("文を消すと、訳とノートと質問から除かれ、原文と音声は残って元に戻せる")
  func remove() async throws {
    let fixture = try WebFixture()
    try await fixture.run { client async throws -> Void in
      _ = try await client.send(.post, "/api/record/start", Client.startBody)
      fixture.play(Sound.voice(6) + Sound.silence(1) + Sound.voice(6))
      _ = try await client.send(.post, "/api/record/stop")
      func isSettled() async throws -> Bool {
        try await eventually {
          let isTranslated = try await fixture.database.translations.countUnfinished() == 0
          return try await fixture.database.talks.find(1)?.noteStatus == .done && isTranslated
        }
      }
      #expect(try await isSettled())
      let path = "/api/segments/1"
      _ = try await client.send(.patch, path, try body("Unwanted", base: base))
      #expect(try await isSettled())
      let audio = try await fixture.service.audio(1).range
      fixture.model.requests.withLock { $0 = [] }

      // 見えていた文と違えば消さない
      #expect(try await client.send(.delete, path, try body(nil, base: base)).status == .conflict)
      let deletion = try body(nil, base: "Unwanted")
      #expect(try await client.send(.delete, path, deletion).status == .noContent)
      #expect(try await client.send(.delete, path, deletion).status == .noContent)
      #expect(try await segment(client)?["text"] as? String == "")
      #expect(try await segment(client)?["translation"] as? String == nil)
      #expect(try await isNoteOutdated(client) == true)
      #expect(try await fixture.database.segments.all(talkID: 1).first?.text == base)
      #expect(try await fixture.service.audio(1).range == audio)

      _ = try await client.send(.post, "/api/talks/1/questions", #"{"text":"要点は?"}"#)
      _ = try await client.send(.post, "/api/talks/1/retry", #"{"remake":true}"#)
      #expect(
        try await eventually {
          let question = try await fixture.database.questions.all(talkID: 1).first
          return question?.status == .done
        })
      #expect(try await isSettled())
      #expect(try await isNoteOutdated(client) == false)
      let inputs = fixture.model.requests.current.map(\.input)
      #expect(!inputs.isEmpty && !inputs.contains { $0.contains("Unwanted") })

      // 消した後でも、直した文にも機械の文にも戻せる
      let undo = try body("Unwanted", base: "")
      #expect(try await client.send(.patch, path, undo).status == .noContent)
      #expect(try await segment(client)?["text"] as? String == "Unwanted")
      #expect(try await isSettled())
      #expect(try await segment(client)?["translation"] as? String != nil)
      #expect(try await client.send(.delete, path, deletion).status == .noContent)
      #expect(try await client.send(.patch, path, try body(nil, base: "")).status == .noContent)
      #expect(try await segment(client)?["text"] as? String == base)
      #expect(try await segment(client)?["original"] == nil)
    }
  }

  @Test("文字起こしし直しても、直した文は元の講演に残り、新しい講演は機械の文から始まる")
  func reprocess() async throws {
    let fixture = try WebFixture()
    try await fixture.run { client async throws -> Void in
      _ = try await client.send(.post, "/api/record/start", Client.startBody)
      fixture.play(Sound.voice(6))
      _ = try await client.send(.post, "/api/record/stop")
      #expect(try await eventually { try await segment(client)?["text"] != nil })
      _ = try await client.send(.patch, "/api/segments/1", try body("Fixed", base: base))
      #expect(
        try await client.send(.post, "/api/talks/1/reprocess", #"{"language":"en"}"#).status == .ok)
      #expect(
        try await eventually {
          try await fixture.database.segments.all(talkID: 2).first?.text != nil
        })
      #expect(try await fixture.database.segments.all(talkID: 2).first?.currentText == base)
      // 失敗した分のやり直しでも消えない
      _ = try await client.send(.post, "/api/talks/1/retry", #"{"remake":false}"#)
      #expect(try await fixture.database.segments.all(talkID: 1).first?.currentText == "Fixed")
    }
  }

  @Test("本人のスマホからは直せ、別のサイトとほかの人からは直せない")
  func permissions() async throws {
    let fixture = try WebFixture()
    let login = try #require(HTTPField.Name("Tailscale-User-Login"))
    try await fixture.run { client async throws -> Void in
      _ = try await client.send(.post, "/api/owner")
      _ = try await client.send(.post, "/api/record/start", Client.startBody)
      fixture.play(Sound.voice(6) + Sound.silence(1))
      #expect(try await eventually { try await segment(client)?["text"] != nil })
      let edit = try body("Fixed", base: base)
      let origin = "https://\(WebFixture.host)"
      for headers: HTTPFields in [
        [login: "other@example.com", .origin: origin], [.origin: "https://evil.example"],
      ] {
        #expect(
          try await client.send(.patch, "/api/segments/1", edit, headers: headers).status
            == .forbidden)
      }
      #expect(
        try await client.send(
          .patch, "/api/segments/1", edit,
          headers: [login: "owner@example.com", .origin: origin]
        ).status == .noContent)
    }
  }
}
