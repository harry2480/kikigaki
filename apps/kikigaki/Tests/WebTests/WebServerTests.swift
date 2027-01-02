import Application
import Domain
import Foundation
import HTTPTypes
import Hummingbird
import HummingbirdTesting
import Infrastructure
import TestSupport
import Testing

@testable import Web

private struct BrokenDetector: SpeechDetector {
  func hasSpeech(_ samples: [Int16]) async throws -> Bool { throw CaptureError.failed("なし") }
}

/// 試験用の接続は宛先の名前を選べないので、ブラウザが送る名前に置き換える。
private struct HostResponder<Base: HTTPResponder>: HTTPResponder {
  let base: Base

  func respond(to request: Request, context: Base.Context) async throws -> Response {
    var head = request.head
    head.authority = WebFixture.host
    return try await base.respond(to: Request(head: head, body: request.body), context: context)
  }
}

struct WebFixture {
  static let host = "127.0.0.1:8787"

  let directory: TemporaryDirectory
  let database: AppDatabase
  let capture = FakeCapture()
  let device = FakeDevice()
  let transcriber = FakeTranscriber(sentences: ["Hello <b>world</b>."])
  let diarizer = FakeDiarizer()
  let model = FakeLanguageModel()
  let owner = FakeOwnerStore()
  let videoSite = FakeVideoSite()
  let network = FakeNetwork()
  /// 時計を進める秒数。
  let elapsed = Locked(0.0)
  /// 入れておくと時計が止まり、`elapsed` の分だけ進む。
  let stoppedAt = Locked<Date?>(nil)
  /// ゴミ箱の代わり。利用者のゴミ箱には入れない。
  let trashed = Locked<[String]>([])
  let isTrashFailing = Locked(false)
  let service: KikigakiService

  /// `directory` を渡すと、前の起動で残ったものの続きから始まる。
  init(in directory: TemporaryDirectory? = nil) throws {
    let directory = try directory ?? TemporaryDirectory()
    self.directory = directory
    database = try AppDatabase(path: directory.path("data.sqlite"))
    let elapsed = elapsed
    let stoppedAt = stoppedAt
    let trashed = trashed
    let isTrashFailing = isTrashFailing
    let folder = try KikigakiFolder(root: directory.url)
    let audio = try WAVFileStore(directory: directory.url.appendingPathComponent("audio"))
    service = KikigakiService(
      .init(
        capture: capture, monitorCapture: FakeCapture(),
        audio: audio, importer: audio, videoSite: videoSite,
        sleepPreventer: FakeSleepPreventer(), makeDetector: { BrokenDetector() },
        transcriber: transcriber, diarizer: diarizer, languageModel: model, network: network,
        device: device,
        external: FakeExternalServices(), owner: owner,
        noteStore: MarkdownNoteStore(directory: folder.notes), log: FakeLog(),
        sessions: database.sessions, talks: database.talks, segments: database.segments,
        pauses: database.pauses, speakers: database.speakers,
        doubts: database.doubts, divisions: database.divisions, terms: database.terms,
        imports: database.imports, notes: database.notes,
        translations: database.translations, digests: database.digests,
        questions: database.questions, photos: database.photos,
        photoStore: FilePhotoStore(directory: folder.photos),
        discarder: TrashDiscarder(folder: folder) { url in
          if isTrashFailing.current, url.pathExtension == "wav" {
            throw CocoaError(.fileNoSuchFile)
          }
          try FileManager.default.removeItem(at: url)
          trashed.withLock { $0.append(url.lastPathComponent) }
        },
        interruptedWork: database.interruptedWork,
        now: { (stoppedAt.current ?? Date()).addingTimeInterval(elapsed.current) }))
  }

  func run(_ body: @escaping @Sendable (Client) async throws -> Void) async throws {
    await service.launch()
    let application = Application(
      responder: HostResponder(base: WebServer(service: service).makeRouter().buildResponder()))
    try await application.test(.router) { try await body(Client(base: $0)) }
    await service.shutdown()
  }

  /// 0.1秒ずつ音を流す。
  func play(_ samples: [Int16]) {
    for start in stride(from: 0, to: samples.count, by: 1_600) {
      capture.send(.samples(Array(samples[start..<min(start + 1_600, samples.count)])))
    }
  }
}

struct Client: Sendable {
  let base: any TestClientProtocol

  /// Mac自身のブラウザからの要求。
  func send(
    _ method: HTTPRequest.Method, _ path: String, _ body: String? = nil,
    headers extra: HTTPFields = [:]
  ) async throws -> (status: HTTPResponse.Status, json: Any?) {
    var headers: HTTPFields = [
      .contentType: "application/json", .origin: "http://\(WebFixture.host)",
    ]
    for field in extra { headers[field.name] = field.value }
    let response = try await base.executeRequest(
      uri: path, method: method, headers: headers, body: body.map { ByteBuffer(string: $0) })
    return (
      response.status, try? JSONSerialization.jsonObject(with: Data(buffer: response.body))
    )
  }

  /// ファイルをそのまま送る。
  func upload(
    _ path: String, _ data: Data
  ) async throws -> (status: HTTPResponse.Status, json: Any?) {
    let response = try await base.executeRequest(
      uri: path, method: .post,
      headers: [
        .origin: "http://\(WebFixture.host)", .contentLength: String(data.count),
      ], body: ByteBuffer(bytes: data))
    return (
      response.status, try? JSONSerialization.jsonObject(with: Data(buffer: response.body))
    )
  }

  static let startBody = #"{"name":"基調講演","language":"en","source":"builtin"}"#
}

@Suite("画面とのやり取り")
struct WebServerTests {
  @Test("録音の開始、一時停止、再開、次の講演、停止ができる")
  func record() async throws {
    let fixture = try WebFixture()
    try await fixture.run { client async throws -> Void in
      #expect(try await client.send(.post, "/api/record/start", Client.startBody).status == .ok)
      fixture.play(Sound.voice(6))
      for (path, body, state) in [
        ("pause", nil, "paused"), ("resume", nil, "recording"),
        ("next", #"{"name":"二本目","language":"ja"}"#, "recording"), ("stop", nil, "stopped"),
      ] as [(String, String?, String)] {
        let result = try await client.send(.post, "/api/record/\(path)", body)
        #expect(result.status == .ok)
        #expect((result.json as? [String: Any])?["state"] as? String == state)
      }
      let isSaved = try await eventually { try await fixture.database.talks.all().count == 2 }
      #expect(isSaved)
      let names = try await fixture.database.talks.all().map(\.name)
      #expect(Set(names) == ["基調講演", "二本目"])
    }
  }

  @Test("次の講演は、押した位置を渡すとそこで区切る")
  func mark() async throws {
    let fixture = try WebFixture()
    try await fixture.run { client async throws -> Void in
      _ = try await client.send(.post, "/api/record/start", Client.startBody)
      let marked = try await client.send(.post, "/api/record/mark")
      #expect(marked.status == .ok)
      let mark = try #require((marked.json as? [String: Any])?["mark"] as? Int)
      #expect(
        try await client.send(.post, "/api/record/unmark", #"{"mark":\#(mark)}"#).status
          == .noContent)
      let next = #"{"name":"二本目","language":"ja","mark":\#(mark)}"#
      #expect(try await client.send(.post, "/api/record/next", next).status == .conflict)
      _ = try await client.send(.post, "/api/record/mark")
      #expect(try await client.send(.post, "/api/record/next", next).status == .ok)
      _ = try await client.send(.post, "/api/record/stop")
    }
  }

  @Test("できない操作はエラーになり、録音は続く")
  func invalidOperations() async throws {
    let fixture = try WebFixture()
    try await fixture.run { client async throws -> Void in
      #expect(try await client.send(.post, "/api/record/pause").status == .conflict)
      _ = try await client.send(.post, "/api/record/start", Client.startBody)
      #expect(
        try await client.send(.post, "/api/record/start", Client.startBody).status == .conflict)
      #expect(try await client.send(.post, "/api/record/resume").status == .conflict)
      #expect(
        try await client.send(.post, "/api/record/next", #"{"name":1}"#).status == .badRequest)
      #expect(await fixture.service.recordingState() == .recording)
      #expect(fixture.capture.stopCount.current == 0)
    }
  }

  @Test("空き容量が5GB未満だと始まらず、理由を返す")
  func diskSpace() async throws {
    let fixture = try WebFixture()
    fixture.device.bytes.withLock { $0 = 4_900_000_000 }
    try await fixture.run { client async throws -> Void in
      let result = try await client.send(.post, "/api/record/start", Client.startBody)
      #expect(result.status == .conflict)
      #expect(((result.json as? [String: Any])?["message"] as? String)?.contains("5GB") == true)
      #expect(fixture.capture.startCount.current == 0)
    }
  }

  @Test("別のサイト、別の名前、本人でない人からの要求を拒む")
  func denied() async throws {
    let fixture = try WebFixture()
    let login = try #require(HTTPField.Name("Tailscale-User-Login"))
    let forwarded = try #require(HTTPField.Name("X-Forwarded-For"))
    try await fixture.run { client async throws -> Void in
      let evil: HTTPFields = [.origin: "https://evil.example"]
      let faked: HTTPFields = [login: "owner@example.com"]
      let nameless: HTTPFields = [forwarded: "100.64.0.1"]
      for headers in [evil, faked, nameless] {
        #expect(
          try await client.send(.post, "/api/record/start", Client.startBody, headers: headers)
            .status == .forbidden)
      }
      #expect(try await client.send(.get, "/api/talks", headers: nameless).status == .forbidden)
      #expect(try await client.send(.get, "/events", headers: evil).status == .forbidden)
      #expect(await fixture.service.recordingState() == .stopped)
    }
  }

  @Test("本人の登録はMacからでき、登録後も外からは変えられない")
  func owner() async throws {
    let fixture = try WebFixture()
    let login = try #require(HTTPField.Name("Tailscale-User-Login"))
    try await fixture.run { client async throws -> Void in
      #expect(try await client.send(.post, "/api/owner").status == .noContent)
      #expect(fixture.owner.load() == "owner@example.com")
      let remote: HTTPFields = [
        login: "owner@example.com", .origin: "https://\(WebFixture.host)",
      ]
      let state = try await client.send(.get, "/api/state", headers: remote)
      #expect(state.status == .ok)
      #expect((state.json as? [String: Any])?["isLocal"] as? Bool == false)
      #expect(try await client.send(.post, "/api/owner", headers: remote).status == .forbidden)
    }
  }

  @Test("画面のファイルを配り、フォルダの外は配らない")
  func files() async throws {
    let fixture = try WebFixture()
    try await fixture.run { client async throws -> Void in
      let response = try await client.base.executeRequest(
        uri: "/", method: .get, headers: [:], body: nil)
      #expect(response.status == .ok)
      #expect(response.headers[.contentSecurityPolicy]?.contains("default-src 'self'") == true)
      #expect(String(buffer: response.body).contains("<title>Kikigaki</title>"))
      let script = try await client.send(.get, "/lib/host.js")
      #expect(script.status == .ok)
      for path in [
        "/../WebServer.swift", "/%2e%2e/%2e%2e/Package.swift", "/ない", "/lib", "/lib%5Chost.js",
        "/%2e%2e%5CWebServer.swift", "/C:/Windows/win.ini", "/%5CWindows%5Cwin.ini", "/NUL",
      ] {
        #expect(try await client.send(.get, path).status != .ok)
      }
      #expect(try await client.send(.get, "/api/ない").status == .notFound)
    }
  }

  @Test("変化は番号の続きから、欠けも重複もなく受け取れる")
  func updates() async throws {
    let fixture = try WebFixture()
    try await fixture.run { client async throws -> Void in
      let first = await fixture.service.cursor
      _ = try await client.send(.post, "/api/record/start", Client.startBody)
      fixture.play(Sound.voice(6) + Sound.silence(1))
      // 画面と同じように、受け取った番号の続きを読んでいく。保存と通知の間に読むこともあるので、
      // 原文を受け取った後に、続きが空になるまで待つ
      var cursor = first
      var segments: [Segment.ID: Segment] = [:]
      var talkIDs: Set<Talk.ID> = []
      var isSettled = false
      let deadline = ContinuousClock.now + .seconds(60)
      while !isSettled, ContinuousClock.now < deadline {
        let updates = try #require(try await fixture.service.updates(after: cursor))
        cursor = updates.cursor
        for segment in updates.segments { segments[segment.id] = segment }
        talkIDs.formUnion(updates.talks.map(\.id))
        isSettled = updates.segments.isEmpty && segments.values.contains { $0.text != nil }
        if !isSettled { try await Task.sleep(for: .milliseconds(10)) }
      }
      #expect(isSettled)
      #expect(segments.values.map(\.text) == ["Hello <b>world</b>."])
      #expect(talkIDs.count == 1)
      // 再起動の前の番号や、でたらめな番号では、すべて読み直させる
      #expect(try await fixture.service.updates(after: "別の起動-0") == nil)
      #expect(try await fixture.service.updates(after: "") == nil)
    }
  }

  @Test("録音だけを続けると処理が止まり、戻すと残りを処理する")
  func suspend() async throws {
    let fixture = try WebFixture()
    fixture.device.powerStatus.withLock { $0 = .init(isPluggedIn: false, percent: 15) }
    fixture.device.bytes.withLock { $0 = 6_000_000_000 }
    try await fixture.run { client async throws -> Void in
      _ = try await client.send(.post, "/api/suspend", #"{"suspended":true}"#)
      _ = try await client.send(.post, "/api/record/start", Client.startBody)
      // 空き容量は10秒ごとに調べる
      fixture.device.bytes.withLock { $0 = 1_000_000_000 }
      fixture.elapsed.withLock { $0 += 10 }
      fixture.play(Sound.voice(6) + Sound.silence(1))
      let isQueued = try await eventually {
        try await fixture.database.segments.countUnfinished() == 1
      }
      #expect(isQueued)
      let live = await fixture.service.live()
      #expect(Set(live.warnings.map(\.id)).isSuperset(of: ["disk", "power", "suspended"]))
      try? await Task.sleep(for: .milliseconds(100))
      #expect(fixture.transcriber.count.current == 0)

      _ = try await client.send(.post, "/api/suspend", #"{"suspended":false}"#)
      let isDone = try await eventually {
        try await fixture.database.segments.countUnfinished() == 0
      }
      #expect(isDone)
    }
  }

  @Test("停止するとノートができ、講演の画面で読める。名前も変えられる")
  func noteAndRename() async throws {
    let fixture = try WebFixture()
    try await fixture.run { client async throws -> Void in
      _ = try await client.send(.post, "/api/record/start", Client.startBody)
      fixture.play(Sound.voice(6))
      _ = try await client.send(.post, "/api/record/stop")
      let isDone = try await eventually {
        try await fixture.database.talks.all().first?.noteStatus == .done
      }
      #expect(isDone)
      let detail = try await client.send(.get, "/api/talks/1").json as? [String: Any]
      #expect((detail?["note"] as? String)?.hasPrefix("# 基調講演") == true)
      let renamed = try await client.send(
        .patch, "/api/talks/1", #"{"name":"新しい名前","language":"ja"}"#)
      #expect(renamed.status == .ok)
      #expect(try await fixture.database.talks.find(1)?.name == "新しい名前")
      #expect(try await client.send(.get, "/api/talks/99").status == .notFound)
      #expect(
        try await client.send(.post, "/api/digests", #"{"talkIds":[1,1]}"#).status == .badRequest)
    }
  }

  @Test("録音中に音が届かなければ警告し、届くと消える")
  func noSound() async throws {
    let fixture = try WebFixture()
    // テストの実行が遅れても、その分を「音が届かない時間」に数えない
    fixture.stoppedAt.withLock { $0 = Date() }
    try await fixture.run { client async throws -> Void in
      @Sendable func isWarned() async -> Bool {
        await fixture.service.live().warnings.contains { $0.id == "noSound" }
      }
      _ = try await client.send(.post, "/api/record/start", Client.startBody)
      #expect(await !isWarned())
      fixture.elapsed.withLock { $0 += 5 }
      #expect(await isWarned())
      // 声が無くても、音が届いていればよい
      fixture.play(Sound.silence(1))
      #expect(await eventually { await !isWarned() })
      fixture.elapsed.withLock { $0 += 5 }
      #expect(await isWarned())
      _ = try await client.send(.post, "/api/record/stop")
      #expect(await !isWarned())
    }
  }

  @Test("終了すると、処理中の区間を保存してからモデルを手放す")
  func shutdownReleasesModel() async throws {
    let fixture = try WebFixture()
    fixture.transcriber.isBlocked.withLock { $0 = true }
    try await fixture.run { client async throws -> Void in
      _ = try await client.send(.post, "/api/record/start", Client.startBody)
      fixture.play(Sound.voice(6))
      _ = try await client.send(.post, "/api/record/stop")
      #expect(try await eventually { fixture.transcriber.count.current == 1 })
      async let shutdown: Void = fixture.service.shutdown()
      try await Task.sleep(for: .milliseconds(100))
      #expect(fixture.transcriber.unloadCount.current == 0)
      fixture.transcriber.isBlocked.withLock { $0 = false }
      await shutdown
      #expect(fixture.transcriber.unloadCount.current == 1)
      #expect(try await fixture.database.segments.all(talkID: 1).first?.text != nil)
    }
  }

  @Test("文字起こしが止まっていても、時間が来たら終了する")
  func shutdownTimesOut() async throws {
    let fixture = try WebFixture()
    fixture.transcriber.isBlocked.withLock { $0 = true }
    try await fixture.run { client async throws -> Void in
      _ = try await client.send(.post, "/api/record/start", Client.startBody)
      fixture.play(Sound.voice(6))
      _ = try await client.send(.post, "/api/record/stop")
      #expect(try await eventually { fixture.transcriber.count.current == 1 })
      await fixture.service.shutdown(timeout: .milliseconds(100))
      #expect(fixture.transcriber.unloadCount.current == 0)
      fixture.transcriber.isBlocked.withLock { $0 = false }
    }
  }

  @Test("用語の追加、変更、削除")
  func terms() async throws {
    let fixture = try WebFixture()
    try await fixture.run { client async throws -> Void in
      let empty = #"{"heard":"","written":" ","note":""}"#
      #expect(try await client.send(.post, "/api/terms", empty).status == .badRequest)
      let body = #"{"heard":"くろーど","written":"Claude","note":""}"#
      #expect(try await client.send(.post, "/api/terms", body).status == .ok)
      #expect(try await client.send(.patch, "/api/terms/1", body).status == .noContent)
      let listed = try await client.send(.get, "/api/terms").json as? [Any]
      #expect(listed?.count == 1)
      #expect(try await client.send(.delete, "/api/terms/1").status == .noContent)
      #expect(try await client.send(.delete, "/api/terms/1").status == .notFound)
    }
  }
}
