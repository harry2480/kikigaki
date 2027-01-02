import Domain
import Foundation
import TestSupport
import Testing

@testable import Application
@testable import Infrastructure
@testable import Web

@Suite("YouTubeの動画と配信")
struct VideoTests {
  private let link = "https://youtu.be/abcDEF_-123"

  private func open(
    _ client: Client, _ url: String, name: String = "", fromStart: Bool = false
  ) async throws -> Int {
    let body =
      #"{"url":"\#(url)","name":"\#(name)","language":"en","fromStart":\#(fromStart)}"#
    return try await client.send(.post, "/api/videos", body).status.code
  }

  private func live(_ client: Client) async throws -> [String: Any] {
    let state = try await client.send(.get, "/api/state").json as? [String: Any]
    return try #require(state?["live"] as? [String: Any])
  }

  private func makeSound(_ fixture: WebFixture) throws -> URL {
    let samples = Sound.voice(6) + Sound.silence(1) + Sound.voice(3)
    let url = fixture.directory.url.appendingPathComponent("sound.wav")
    try
      (WAVHeader.make(dataBytes: samples.count * 2)
      + samples.map(\.littleEndian).withUnsafeBytes { Data($0) }).write(to: url)
    return url
  }

  @Test("終わった動画は裏で取り込み、公開した時刻と題名を使う")
  func importsVideo() async throws {
    let fixture = try WebFixture()
    let file = try makeSound(fixture)
    fixture.videoSite.file.withLock { $0 = file }
    fixture.videoSite.isHeld.withLock { $0 = true }
    try await fixture.run { client async throws -> Void in
      #expect(try await open(client, link) == 200)
      let running = try await live(client)
      let preparation = running["preparation"] as? [String: Any]
      #expect(preparation?["step"] as? String == "downloading")
      #expect(
        try await eventually {
          let part = try await live(client)["preparation"] as? [String: Any]
          return part?["percent"] as? Int == 40
        })
      // 受け取っている間は、もう1つ始められない
      #expect(try await open(client, link) == 409)
      fixture.videoSite.isHeld.withLock { $0 = false }
      #expect(
        try await eventually {
          (try await live(client)["video"] as? [String: Any])?["talkId"] != nil
        })
      let talk = try #require(try await fixture.database.talks.all().first)
      #expect(talk.name == "公開の講演")
      #expect(talk.startedAt == Date(timeIntervalSince1970: 1_700_000_000))
      #expect(talk.language == .english)
      #expect(try await live(client)["preparation"] == nil)
      #expect(try await eventually { fixture.videoSite.discarded.current.last == [] })
      #expect(try await fixture.database.imports.all().isEmpty)
    }
  }

  @Test("取り込めなければ理由を残し、やめたときは残さない。その後は録音できる")
  func failsAndCancels() async throws {
    let fixture = try WebFixture()
    try await fixture.run { client async throws -> Void in
      #expect(try await open(client, link) == 200)
      #expect(
        try await eventually {
          (try await live(client)["video"] as? [String: Any])?["problem"] as? String
            == "音を受け取れませんでした。同じURLをもう一度入れると、受け取った所から続けます"
        })
      // 起動したときの片付けだけで、受け取った所までは消していない
      #expect(fixture.videoSite.discarded.current.count == 1)
      fixture.videoSite.isHeld.withLock { $0 = true }
      #expect(try await open(client, link) == 200)
      #expect(try await client.send(.delete, "/api/videos").status == .noContent)
      #expect(
        try await eventually {
          let state = try await live(client)
          return state["video"] == nil && state["preparation"] == nil
        })
      #expect(try await fixture.database.talks.all().isEmpty)
      // やめたものは、次の起動でも続けない
      #expect(try await fixture.database.imports.all().isEmpty)
      #expect(fixture.videoSite.discarded.current.count == 2)
      let body = #"{"name":"","language":"auto","source":"builtin"}"#
      #expect(try await client.send(.post, "/api/record/start", body).status == .ok)
    }
  }

  @Test("配信中なら録音を始め、配信が終わると録音も終わる")
  func recordsBroadcast() async throws {
    let fixture = try WebFixture()
    fixture.videoSite.video.withLock {
      $0 = Video(title: "生の配信", state: .live, startedAt: nil, seconds: nil)
    }
    try await fixture.run { client async throws -> Void in
      #expect(try await open(client, link, name: "基調講演") == 200)
      #expect(fixture.capture.source.current?.kind == .broadcast)
      #expect(fixture.capture.source.current?.id == "abcDEF_-123")
      let state = try await live(client)
      #expect(state["state"] as? String == "recording")
      #expect(state["talkName"] as? String == "基調講演")
      #expect(state["source"] as? String == "生の配信")
      #expect(try await open(client, link) == 409)
      fixture.play(Sound.voice(3))
      fixture.capture.send(.ended)
      #expect(try await eventually { try await live(client)["state"] as? String == "stopped" })
      #expect(
        try await eventually {
          try await fixture.database.talks.all().first?.end == AudioPosition(seconds: 3)
        })
    }
  }

  @Test("配信の最初から録音すると、配信の時刻で記録し、追いつくまでは区切らない")
  func recordsFromStart() async throws {
    let fixture = try WebFixture()
    let startedAt = Date(timeIntervalSinceNow: -3_600)
    fixture.videoSite.video.withLock {
      $0 = Video(title: "生の配信", state: .live, startedAt: startedAt, seconds: nil)
    }
    try await fixture.run { client async throws -> Void in
      fixture.videoSite.isPlayableFromStart.withLock { $0 = false }
      #expect(try await open(client, link, fromStart: true) == 400)
      fixture.videoSite.isPlayableFromStart.withLock { $0 = true }
      #expect(try await open(client, link, fromStart: true) == 200)
      #expect(fixture.capture.source.current?.kind == .broadcastFromStart)
      fixture.play(Sound.voice(6) + Sound.silence(1) + Sound.voice(3))
      #expect(try await eventually { try await live(client)["seconds"] as? Int == 10 })
      let behind = try #require(try await live(client)["behindSeconds"] as? Int)
      // 10秒分を受け取ったので、始まりからの時間より10秒だけ少ない。遅い機械では、その間にも時間が進む
      let longest = Int(Date().timeIntervalSince(startedAt)) - 10
      #expect((3_590...longest).contains(behind))
      #expect(try await client.send(.post, "/api/record/pause").status == .conflict)
      #expect(try await client.send(.post, "/api/record/mark").status == .conflict)
      #expect(try await client.send(.post, "/api/record/stop").status == .ok)
      #expect(
        try await eventually {
          try await fixture.database.talks.all().first?.end == AudioPosition(seconds: 10)
        })
      let talk = try #require(try await fixture.database.talks.all().first)
      #expect(abs(talk.startedAt.timeIntervalSince(startedAt)) < 0.01)
      let segments = try await fixture.database.segments.all(talkID: talk.id)
      #expect(segments.count == 2)
      for segment in segments {
        let expected = startedAt.addingTimeInterval(segment.range.start.seconds)
        #expect(abs(segment.startedAt.timeIntervalSince(expected)) < 0.2)
      }

      fixture.videoSite.video.withLock {
        $0 = Video(
          title: "x", state: .live, startedAt: Date(timeIntervalSinceNow: -13 * 3_600),
          seconds: nil)
      }
      #expect(try await open(client, link, fromStart: true) == 400)
    }
  }

  @Test("yt-dlpの版を出し、裏で更新する。その間は動画を始めず、録音はできる")
  func updatesTool() async throws {
    let fixture = try WebFixture()
    fixture.videoSite.isHeld.withLock { $0 = true }
    try await fixture.run { client async throws -> Void in
      @Sendable func tool() async throws -> [String: Any] {
        try #require(try await client.send(.get, "/api/videos/tool").json as? [String: Any])
      }
      #expect(try await tool()["version"] as? String == "2026.01.01")
      #expect(try await client.send(.post, "/api/videos/tool").status == .accepted)
      #expect(try await tool()["isUpdating"] as? Bool == true)
      #expect(try await open(client, link) == 409)
      let body = #"{"name":"","language":"auto","source":"builtin"}"#
      #expect(try await client.send(.post, "/api/record/start", body).status == .ok)
      fixture.videoSite.isHeld.withLock { $0 = false }
      #expect(try await eventually { try await tool()["isUpdating"] as? Bool == false })
      #expect(try await tool()["version"] as? String == "2026.02.02")

      // 録音中は、新しく始めない
      #expect(try await client.send(.post, "/api/videos/tool").status == .conflict)
      #expect(try await client.send(.post, "/api/record/stop").status == .ok)
      fixture.videoSite.updateError.withLock { $0 = .notUpdated("brew upgrade yt-dlp") }
      #expect(try await client.send(.post, "/api/videos/tool").status == .accepted)
      #expect(
        try await eventually {
          (try await tool()["problem"] as? String)?.contains("brew upgrade yt-dlp") == true
        })
      fixture.videoSite.versions.withLock { $0 = [] }
      #expect(try await tool()["version"] == nil)
    }
  }

  @Test("始める前に題名と長さを返し、何も取り込まない")
  func findsTitle() async throws {
    let fixture = try WebFixture()
    try await fixture.run { client async throws -> Void in
      @Sendable func info(_ url: String) async throws -> (Int, [String: Any]?) {
        let response = try await client.send(.post, "/api/videos/info", #"{"url":"\#(url)"}"#)
        return (response.status.code, response.json as? [String: Any])
      }
      let (code, found) = try await info(link)
      #expect(code == 200)
      #expect(found?["title"] as? String == "公開の講演")
      #expect(found?["state"] as? String == "finished")
      #expect(found?["seconds"] as? Int == 10)
      #expect(try await live(client)["preparation"] == nil)
      #expect(try await fixture.database.talks.all().isEmpty)

      #expect(try await info("https://example.com/x").0 == 400)
      #expect(fixture.videoSite.links.current.count == 1)
      fixture.videoSite.findError.withLock { $0 = .unavailable }
      #expect(try await info(link).0 == 503)
    }
  }

  @Test("URLの誤り、これからの配信、足りないプログラムを知らせる")
  func rejects() async throws {
    let fixture = try WebFixture()
    try await fixture.run { client async throws -> Void in
      #expect(try await open(client, "https://example.com/x") == 400)
      #expect(fixture.videoSite.links.current.isEmpty)
      fixture.videoSite.findError.withLock { $0 = .notInstalled("yt-dlp") }
      #expect(try await open(client, link) == 503)
      fixture.videoSite.findError.withLock { $0 = nil }
      fixture.videoSite.video.withLock {
        $0 = Video(title: "x", state: .upcoming, startedAt: nil, seconds: nil)
      }
      #expect(try await open(client, link) == 400)
      #expect(try await live(client)["state"] as? String == "stopped")
    }
  }
}
