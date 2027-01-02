import Domain
import Foundation
import TestSupport
import Testing

@testable import Application
@testable import Infrastructure
@testable import Web

extension KikigakiService {
  /// ほかの音声を準備していることにする。
  fileprivate func setPreparing(_ value: Bool) { isPreparing = value }
}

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

  private func imports(_ client: Client) async throws -> [[String: Any]] {
    try #require(try await live(client)["imports"] as? [[String: Any]])
  }

  /// 裏で進めている取り込みの段階。終わったものは出ない。
  private func steps(_ client: Client) async throws -> [String] {
    try await imports(client).compactMap {
      ($0["preparation"] as? [String: Any])?["step"] as? String
    }
  }

  /// 一番新しい講演の、元の動画。
  private func videoURL(_ fixture: WebFixture, _ client: Client) async throws -> String? {
    let talk = try #require(try await fixture.database.talks.all().max { $0.id < $1.id })
    let detail = try await client.send(.get, "/api/talks/\(talk.id)").json as? [String: Any]
    return try #require(detail)["videoUrl"] as? String
  }

  private func makeSound(_ fixture: WebFixture, seconds: Double = 6) throws -> URL {
    let samples = Sound.voice(seconds) + Sound.silence(1) + Sound.voice(3)
    let url = fixture.directory.url.appendingPathComponent("sound\(seconds).wav")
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
      #expect(
        try await eventually {
          let part = try await imports(client).first?["preparation"] as? [String: Any]
          return part?["step"] as? String == "downloading" && part?["percent"] as? Int == 40
        })
      // 同じ動画は、受け取っている間はもう一度始められない
      #expect(try await open(client, link) == 409)
      fixture.videoSite.isHeld.withLock { $0 = false }
      #expect(
        try await eventually {
          try await imports(client).first?["talkId"] != nil
        })
      let talk = try #require(try await fixture.database.talks.all().first)
      #expect(talk.name == "公開の講演")
      #expect(talk.startedAt == Date(timeIntervalSince1970: 1_700_000_000))
      #expect(talk.language == .english)
      #expect(
        try await videoURL(fixture, client) == "https://www.youtube.com/watch?v=abcDEF_-123")
      #expect(try await steps(client).isEmpty)
      #expect(try await eventually { fixture.videoSite.discarded.current.last == [] })
      #expect(try await fixture.database.imports.all().isEmpty)
    }
  }

  @Test("いくつも入れると3つずつ受け取り、1つをやめてもほかは続ける")
  func importsSeveral() async throws {
    let fixture = try WebFixture()
    let ids = (1...5).map { "abcDEF_-12\($0)" }
    for (index, id) in ids.enumerated() {
      let file = try makeSound(fixture, seconds: Double(index + 4))
      fixture.videoSite.files.withLock { $0[id] = file }
    }
    fixture.videoSite.isHeld.withLock { $0 = true }
    try await fixture.run { client async throws -> Void in
      for id in ids { #expect(try await open(client, "https://youtu.be/\(id)", name: id) == 200) }
      #expect(
        try await eventually {
          try await steps(client)
            == ["downloading", "downloading", "downloading", "queued", "queued"]
        })
      // 受け取りの途中は、更新しない
      #expect(try await client.send(.post, "/api/videos/tool").status == .conflict)

      // 受け取り中の1つと、順番待ちの1つをやめる
      let items = try await imports(client)
      for index in [0, 4] {
        let id = try #require(items[index]["id"] as? Int)
        #expect(try await client.send(.delete, "/api/videos/\(id)").status == .noContent)
      }
      #expect(
        try await eventually {
          try await steps(client) == ["downloading", "downloading", "downloading"]
        })
      // ほかの動画の、受け取りかけのものは消さない
      let kept = Set(ids[1...3])
      #expect(
        fixture.videoSite.discarded.current.last.map { kept.isSubset(of: $0.map(\.id)) } == true)

      fixture.videoSite.isHeld.withLock { $0 = false }
      #expect(
        try await eventually { try await fixture.database.talks.all().count == 3 })
      #expect(Set(try await fixture.database.talks.all().map(\.name)) == kept)
      #expect(try await eventually { try await steps(client).isEmpty })
      // できた講演の知らせは、一番新しいものだけを残す
      #expect(try await imports(client).count == 1)
      #expect(try await fixture.database.imports.all().isEmpty)
      #expect(try await client.send(.post, "/api/videos/tool").status == .accepted)
    }
  }

  @Test("音の形を変えるのは1つずつ。ファイルの取り込みも、断らずに順番を待つ")
  func convertsInTurn() async throws {
    let fixture = try WebFixture()
    let file = try makeSound(fixture)
    fixture.videoSite.file.withLock { $0 = file }
    let upload = try Data(contentsOf: try makeSound(fixture, seconds: 5))
    try await fixture.run { client async throws -> Void in
      await fixture.service.setPreparing(true)
      #expect(try await open(client, link) == 200)
      #expect(try await eventually { try await steps(client) == ["received"] })
      // 受け取り終えた後は、やめられない
      let id = try #require(try await imports(client).first?["id"] as? Int)
      #expect(try await client.send(.delete, "/api/videos/\(id)").status == .noContent)
      async let uploaded = client.upload(
        "/api/import?name=a&language=en&file=a.wav&endedAt=1700000000000", upload)
      #expect(
        try await eventually {
          (try await live(client)["preparation"] as? [String: Any])?["step"] as? String
            == "received"
        })
      #expect(try await fixture.database.talks.all().isEmpty)
      await fixture.service.setPreparing(false)
      #expect(try await uploaded.status == .ok)
      #expect(try await eventually { try await fixture.database.talks.all().count == 2 })
    }
  }

  @Test("取り込めなければ理由を残し、やめたときは残さない。その後は録音できる")
  func failsAndCancels() async throws {
    let fixture = try WebFixture()
    try await fixture.run { client async throws -> Void in
      #expect(try await open(client, link) == 200)
      #expect(
        try await eventually {
          try await imports(client).first?["problem"] as? String
            == "音を受け取れませんでした。同じURLをもう一度入れると、受け取った所から続けます"
        })
      // 起動したときの片付けだけで、受け取った所までは消していない
      #expect(fixture.videoSite.discarded.current.count == 1)
      fixture.videoSite.isHeld.withLock { $0 = true }
      #expect(try await open(client, link) == 200)
      // 入れ直すと、前の失敗の知らせは消える
      let items = try await imports(client)
      #expect(items.count == 1)
      let id = try #require(items.first?["id"] as? Int)
      #expect(try await client.send(.delete, "/api/videos/\(id)").status == .noContent)
      #expect(try await eventually { try await imports(client).isEmpty })
      #expect(try await fixture.database.talks.all().isEmpty)
      // やめたものは、次の起動でも続けない
      #expect(try await fixture.database.imports.all().isEmpty)
      #expect(fixture.videoSite.discarded.current.count == 2)

      // 失敗の知らせは閉じられる
      fixture.videoSite.isHeld.withLock { $0 = false }
      #expect(try await open(client, link) == 200)
      #expect(
        try await eventually { try await imports(client).first?["problem"] != nil })
      let failed = try #require(try await imports(client).first?["id"] as? Int)
      #expect(try await client.send(.delete, "/api/videos/\(failed)").status == .noContent)
      #expect(try await imports(client).isEmpty)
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
      #expect(
        try await videoURL(fixture, client) == "https://www.youtube.com/watch?v=abcDEF_-123")

      // 録音した配信でも、終わった後の動画は断らずに取り込む
      let file = try makeSound(fixture)
      fixture.videoSite.file.withLock { $0 = file }
      fixture.videoSite.video.withLock {
        $0 = Video(title: "終わった配信", state: .finished, startedAt: nil, seconds: 10)
      }
      #expect(try await open(client, link) == 200)
      #expect(try await eventually { try await fixture.database.talks.all().count == 2 })

      // マイクの録音には出さない
      _ = try await client.send(.post, "/api/record/start", Client.startBody)
      #expect(try await eventually { try await fixture.database.talks.all().count == 3 })
      #expect(try await videoURL(fixture, client) == nil)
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
      #expect(try await imports(client).isEmpty)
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
