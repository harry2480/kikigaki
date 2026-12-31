import Foundation
import TestSupport
import Testing

@testable import Web

@Suite("書きかけの文の表示")
struct DraftTests {
  private func draft(_ client: Client) async throws -> [String: Any]? {
    let state = try await client.send(.get, "/api/state").json as? [String: Any]
    return (state?["live"] as? [String: Any])?["draft"] as? [String: Any]
  }

  @Test("区切れる前から画面に届き、停止すると消える")
  func live() async throws {
    let fixture = try WebFixture()
    try await fixture.run { client async throws -> Void in
      let body = #"{"name":"","language":"auto","source":"builtin"}"#
      _ = try await client.send(.post, "/api/record/start", body)
      fixture.play(Sound.voice(3))
      #expect(try await eventually { try await draft(client) != nil })
      let shown = try await draft(client)
      #expect(shown?["text"] as? String == "Hello <b>world</b>.")
      #expect(shown?["position"] as? Double == 0)
      // 正式な文字起こしは、まだ始まっていない
      #expect(fixture.transcriber.count.current == 0)
      _ = try await client.send(.post, "/api/record/stop")
      #expect(try await draft(client) == nil)
    }
  }
}
