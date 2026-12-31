import Domain
import Foundation
import TestSupport
import Testing

@testable import Web

@Suite("録音元")
struct SourceTests {
  private func live(_ client: Client) async throws -> [String: Any]? {
    let state = try await client.send(.get, "/api/state").json as? [String: Any]
    return state?["live"] as? [String: Any]
  }

  private func warnings(_ client: Client) async throws -> [String] {
    (try await live(client)?["warnings"] as? [[String: Any]] ?? [])
      .compactMap { $0["message"] as? String }
  }

  @Test("マイク、アプリ、Macの音すべてから選べ、無いものは選べない")
  func choices() async throws {
    let fixture = try WebFixture()
    try await fixture.run { client async throws -> Void in
      let state = try await client.send(.get, "/api/state").json as? [String: Any]
      let sources = state?["sources"] as? [[String: Any]] ?? []
      #expect(
        sources.compactMap { $0["kind"] as? String }
          == ["builtInMicrophone", "microphone", "app", "system"])
      let missing = #"{"name":"","language":"auto","source":"app:none"}"#
      #expect(
        try await client.send(.post, "/api/record/start", missing).status == .conflict)
      #expect(fixture.capture.startCount.current == 0)
    }
  }

  @Test("選んだアプリが終わると、マイクに変えずに待ち、戻ると続きを録る")
  func waits() async throws {
    let fixture = try WebFixture()
    try await fixture.run { client async throws -> Void in
      let body = #"{"name":"","language":"auto","source":"app:meeting"}"#
      #expect(try await client.send(.post, "/api/record/start", body).status == .ok)
      #expect(fixture.capture.source.current == FakeCapture.app)
      fixture.capture.send(.unavailable)
      #expect(
        try await eventually {
          try await warnings(client).contains("「会議アプリ」の音を待っています。鳴り始めると録音に戻ります")
        })
      #expect(try await live(client)?["source"] as? String == "会議アプリ")
      fixture.capture.send(.samples(Sound.voice(1)))
      #expect(
        try await eventually {
          try await !warnings(client).contains { $0.contains("待っています") }
        })
      #expect(fixture.capture.startCount.current == 1)
      _ = try await client.send(.post, "/api/record/stop")
    }
  }
}
