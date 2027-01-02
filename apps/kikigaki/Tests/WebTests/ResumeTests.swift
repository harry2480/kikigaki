import Domain
import Foundation
import TestSupport
import Testing

@testable import Application
@testable import Infrastructure
@testable import Web

@Suite("アプリを終えた後の続き")
struct ResumeTests {
  private func sound() -> Data {
    let samples = Sound.voice(6) + Sound.silence(1) + Sound.voice(3)
    return WAVHeader.make(dataBytes: samples.count * 2)
      + samples.map(\.littleEndian).withUnsafeBytes { Data($0) }
  }

  private func live(_ client: Client) async throws -> [String: Any] {
    let state = try await client.send(.get, "/api/state").json as? [String: Any]
    return try #require(state?["live"] as? [String: Any])
  }

  private func imported(_ client: Client) async throws -> [String: Any]? {
    (try await live(client)["imports"] as? [[String: Any]])?.first
  }

  private func step(_ client: Client) async throws -> String? {
    (try await imported(client)?["preparation"] as? [String: Any])?["step"] as? String
  }

  private func request(_ source: ImportRequest.Source) -> ImportRequest {
    ImportRequest(
      source: source, name: "催し", language: .english,
      firstEndedAt: Date(timeIntervalSince1970: 1_700_000_000), hasManyTalks: false)
  }

  /// 続きから進み、講演が1つだけできる。
  private func expectOneTalk(_ fixture: WebFixture, _ client: Client) async throws {
    #expect(
      try await eventually {
        try await imported(client)?["talkId"] != nil
      })
    let talks = try await fixture.database.talks.all()
    #expect(talks.map(\.name) == ["催し"])
    #expect(talks.first?.language == .english)
    #expect(talks.first?.end == AudioPosition(seconds: 10))
    #expect(try await fixture.database.sessions.all().count == 1)
    #expect(try await fixture.database.imports.all().isEmpty)
  }

  @Test("動画を受け取る途中で終えると、次の起動で続きから取り込む。つながるまでは待つ")
  func resumesDownload() async throws {
    let directory = try TemporaryDirectory()
    let first = try WebFixture(in: directory)
    first.videoSite.isHeld.withLock { $0 = true }
    try await first.run { client async throws -> Void in
      let body = #"{"url":"https://youtu.be/abcDEF_-123","name":"催し","language":"en"}"#
      #expect(try await client.send(.post, "/api/videos", body).status == .ok)
      #expect(
        try await eventually { try await step(client) == "downloading" })
    }
    let link = try #require(VideoLink(id: "abcDEF_-123"))
    let held = try #require(try await first.database.imports.all().first)
    #expect(held.request.source == .video(link))

    let second = try WebFixture(in: directory)
    let file = directory.url.appendingPathComponent("sound.wav")
    try sound().write(to: file)
    second.videoSite.file.withLock { $0 = file }
    second.network.online.withLock { $0 = false }
    try await second.run { client async throws -> Void in
      #expect(
        try await eventually {
          try await step(client) == "waiting"
        })
      #expect(try await imported(client)?["isResuming"] as? Bool == true)
      #expect(second.videoSite.discarded.current == [[link]])
      second.network.online.withLock { $0 = true }
      try await expectOneTalk(second, client)
    }
  }

  @Test("いくつもの取り込みの途中で終えても、すべてを続きから進める")
  func resumesSeveral() async throws {
    let fixture = try WebFixture()
    let ids = (1...4).map { "abcDEF_-12\($0)" }
    for (index, id) in ids.enumerated() {
      let link = try #require(VideoLink(id: id))
      _ = try await fixture.database.imports.add(request(.video(link)))
      let samples = Sound.voice(Double(index + 2))
      let file = fixture.directory.url.appendingPathComponent("\(id).wav")
      try
        (WAVHeader.make(dataBytes: samples.count * 2)
        + samples.map(\.littleEndian).withUnsafeBytes { Data($0) }).write(to: file)
      fixture.videoSite.files.withLock { $0[id] = file }
    }
    try await fixture.run { _ async throws -> Void in
      #expect(try await eventually { try await fixture.database.talks.all().count == 4 })
      #expect(try await fixture.database.imports.all().isEmpty)
      #expect(fixture.videoSite.discarded.current.first?.map(\.id) == ids)
    }
  }

  @Test("送り終えたファイルの取り込みも、続きから進める")
  func resumesUpload() async throws {
    let fixture = try WebFixture()
    let store = try WAVFileStore(directory: fixture.directory.url.appendingPathComponent("audio"))
    let upload = try store.makeUpload(fileName: "a.wav")
    try sound().write(to: upload)
    _ = try await fixture.database.imports.add(request(.files([upload.lastPathComponent])))
    try await fixture.run { client async throws -> Void in
      try await expectOneTalk(fixture, client)
      #expect(!FileManager.default.fileExists(atPath: upload.path))
    }
  }

  @Test("形を変え終えた音は、録音として直さず、続きから講演にする")
  func resumesCutting() async throws {
    let fixture = try WebFixture()
    let store = try WAVFileStore(directory: fixture.directory.url.appendingPathComponent("audio"))
    let upload = try store.makeUpload(fileName: "a.wav")
    try sound().write(to: upload)
    let pending = try await fixture.database.imports.add(
      request(.files([upload.lastPathComponent])))
    let audio = try store.adopt(
      [upload], firstEndedAt: pending.request.firstEndedAt, now: Date()
    ) { _ in }
    try await fixture.database.imports.setAudio(audio, id: pending.id)
    // 変え終えたので、元のファイルはもう使わない
    store.discard(upload)
    try await fixture.run { client async throws -> Void in
      try await expectOneTalk(fixture, client)
    }
  }

  @Test("きちんと終わらずに3回始めた取り込みは、やめる")
  func stopsRepeatedCrash() async throws {
    let fixture = try WebFixture()
    let pending = try await fixture.database.imports.add(request(.files(["a.wav"])))
    for _ in 0..<3 { try await fixture.database.imports.begin(pending.id) }
    try await fixture.run { client async throws -> Void in
      #expect(
        try await eventually {
          (try await imported(client)?["problem"] as? String)?
            .contains("何度も止まった") == true
        })
      #expect(try await fixture.database.imports.all().isEmpty)
      #expect(try await fixture.database.talks.all().isEmpty)
    }
  }

  @Test("話者を見分ける途中で終えると、次の起動でやり直す。落ちたときは失敗にする")
  func resumesSpeakers() async throws {
    let directory = try TemporaryDirectory()
    let first = try WebFixture(in: directory)
    first.diarizer.isBlocked.withLock { $0 = true }
    try await first.run { client async throws -> Void in
      let path = "/api/import?name=a&language=en&file=a.wav&endedAt=1700000000000"
      #expect(try await client.upload(path, sound()).status == .ok)
      #expect(
        try await eventually {
          try await first.database.talks.all().first?.speakerStatus == .processing
        })
    }
    #expect(try await first.database.talks.all().first?.speakerStatus == .pending)
    let second = try WebFixture(in: directory)
    try await second.run { _ async throws -> Void in
      #expect(
        try await eventually {
          try await second.database.talks.all().first?.speakerStatus == .done
        })
    }
  }
}
