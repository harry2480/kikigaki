import Domain
import Foundation
import HTTPTypes
import Infrastructure
import NIOCore
import TestSupport
import Testing

@testable import Web

private let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3, 4])

private func wav(_ samples: [Int16]) -> Data {
  WAVHeader.make(dataBytes: samples.count * 2)
    + samples.map(\.littleEndian).withUnsafeBytes { Data($0) }
}

@Suite("講演を後から使う機能")
struct ExtrasTests {
  /// 10秒の音を取り込んだ講演。
  private func importTalk(_ client: Client, _ data: Data? = nil) async throws -> Int64 {
    let data = data ?? wav(Sound.voice(6) + Sound.silence(1) + Sound.voice(3))
    let result = try await client.upload(
      "/api/import?name=%E5%8F%96%E8%BE%BC&language=en&file=a.wav&endedAt=1700000000000", data)
    #expect(result.status == .ok)
    return try #require((result.json as? [String: Any])?["id"] as? Int64)
  }

  @Test("取り込んだ音声が、録音と同じようにノートまで進む")
  func importsAudio() async throws {
    let fixture = try WebFixture()
    try await fixture.run { client async throws -> Void in
      let id = try await importTalk(client)
      let isDone = try await eventually {
        try await fixture.database.talks.find(id)?.noteStatus == .done
      }
      #expect(isDone)
      let talk = try #require(try await fixture.database.talks.find(id))
      #expect(talk.name == "取込")
      #expect(talk.end == AudioPosition(seconds: 10))
      #expect(talk.startedAt == Date(timeIntervalSince1970: 1_700_000_000 - 10))
      let segments = try await fixture.database.segments.all(talkID: id)
      #expect(segments.count == 2)
      #expect(segments.allSatisfy { $0.status == .done })
      #expect(try await fixture.database.sessions.all().allSatisfy { $0.endedAt != nil })
    }
  }

  @Test("取り込んだ講演の、文字にし終えた数を知らせ、準備の表示は残さない")
  func reportsWorks() async throws {
    let fixture = try WebFixture()
    fixture.transcriber.isBlocked.withLock { $0 = true }
    try await fixture.run { client async throws -> Void in
      let id = try await importTalk(client)
      @Sendable func live() async throws -> [String: Any]? {
        (try await client.send(.get, "/api/state").json as? [String: Any])?["live"]
          as? [String: Any]
      }
      let blocked = try await live()
      let works = blocked?["works"] as? [[String: Any]]
      #expect(works?.count == 1)
      #expect(works?.first?["talkId"] as? Int64 == id)
      #expect(works?.first?["kind"] as? String == "transcription")
      #expect(works?.first?["done"] as? Int == 0)
      #expect(works?.first?["total"] as? Int == 2)
      #expect(blocked?["preparation"] == nil)
      fixture.transcriber.isBlocked.withLock { $0 = false }
      let isDone = try await eventually { (try await live()?["works"] as? [Any])?.isEmpty == true }
      #expect(isDone)
    }
  }

  @Test("分かれたファイルを、1つの講演につなぐ")
  func joinsAudio() async throws {
    let fixture = try WebFixture()
    try await fixture.run { client async throws -> Void in
      let parts = [wav(Sound.voice(6) + Sound.silence(1)), wav(Sound.voice(3)), Data([1, 2, 3])]
      func upload(_ sizes: [Int], _ parts: ArraySlice<Data>) async throws -> (
        status: HTTPResponse.Status, json: Any?
      ) {
        let files = parts.map { _ in "&file=a.wav" }.joined()
        let sizes = sizes.map(String.init).joined(separator: ",")
        return try await client.upload(
          "/api/import?name=&language=en&sizes=\(sizes)&endedAt=1700000000000\(files)",
          parts.reduce(Data(), +))
      }
      let joined = try await upload(parts[..<2].map(\.count), parts[..<2])
      #expect(joined.status == .ok)
      let id = try #require((joined.json as? [String: Any])?["id"] as? Int64)
      let talks = try await fixture.database.talks.all()
      #expect(talks.map(\.id) == [id])
      #expect(talks.first?.end == AudioPosition(seconds: 10))
      #expect(talks.first?.startedAt == Date(timeIntervalSince1970: 1_700_000_000 - 7))

      let broken = try await upload(parts.map(\.count), parts[...])
      #expect(broken.status == .unprocessableContent)
      #expect(((broken.json as? [String: Any])?["message"] as? String)?.contains("3つ目") == true)
      let total = parts[0].count + parts[1].count
      for sizes in [[total], [total, 0], [1, 2], [-1, total + 1]] {
        #expect(try await upload(sizes, parts[..<2]).status == .badRequest)
      }
      #expect(try await fixture.database.talks.all().count == 1)
      let importing = fixture.directory.url.appendingPathComponent("audio/.importing")
      #expect(try FileManager.default.contentsOfDirectory(atPath: importing.path).isEmpty)
    }
  }

  @Test("読めないファイル、録音中、空き容量不足では取り込まず、記録も残さない")
  func refusesImport() async throws {
    let fixture = try WebFixture()
    try await fixture.run { client async throws -> Void in
      let path = "/api/import?name=&language=auto&file=a.wav&endedAt=1700000000000"
      let broken = try await client.upload(path, Data(repeating: 7, count: 5_000))
      #expect(broken.status == .unprocessableContent)
      #expect(try await fixture.database.sessions.all().isEmpty)
      let audio = fixture.directory.url.appendingPathComponent("audio")
      #expect(
        try FileManager.default.contentsOfDirectory(atPath: audio.path) == [".importing"])
      #expect(
        try FileManager.default.contentsOfDirectory(
          atPath: audio.appendingPathComponent(".importing").path) == [])

      fixture.device.bytes.withLock { $0 = 5_000_000_100 }
      #expect(try await client.upload(path, wav(Sound.voice(1))).status == .conflict)
      fixture.device.bytes.withLock { $0 = 100_000_000_000 }
      _ = try await client.send(.post, "/api/record/start", Client.startBody)
      #expect(try await client.upload(path, wav(Sound.voice(1))).status == .conflict)
      #expect(await fixture.service.recordingState() == .recording)
    }
  }

  @Test("音声は求めた範囲だけを返し、Macの外には渡さない")
  func playsAudio() async throws {
    let fixture = try WebFixture()
    let login = try #require(HTTPField.Name("Tailscale-User-Login"))
    try await fixture.run { client async throws -> Void in
      let data = wav(Sound.voice(10))
      let path = "/api/talks/\(try await importTalk(client, data))/audio"
      let whole = try await client.base.executeRequest(
        uri: path, method: .get, headers: [:], body: nil)
      #expect(whole.status == .ok)
      #expect(Data(buffer: whole.body) == data)
      for (header, range) in [
        ("bytes=0-1", 0..<2), ("bytes=40-101", 40..<102), ("bytes=201-", 201..<data.count),
        ("bytes=-7", data.count - 7..<data.count),
      ] {
        let part = try await client.base.executeRequest(
          uri: path, method: .get, headers: [.range: header], body: nil)
        #expect(part.status == .partialContent)
        #expect(Data(buffer: part.body) == data[range])
        #expect(
          part.headers[.contentRange]
            == "bytes \(range.lowerBound)-\(range.upperBound - 1)/\(data.count)")
      }
      #expect(
        try await client.send(.get, path, headers: [.range: "bytes=99999999-"]).status
          == .rangeNotSatisfiable)

      // 登録した本人のスマホにも渡さない
      _ = try await client.send(.post, "/api/owner")
      let remote: HTTPFields = [
        login: "owner@example.com", .origin: "https://\(WebFixture.host)",
      ]
      #expect(try await client.send(.get, "/api/talks", headers: remote).status == .ok)
      #expect(try await client.send(.get, path, headers: remote).status == .forbidden)
    }
  }

  @Test("文字起こしし直すと別の講演が増え、元の講演は変わらない")
  func reprocesses() async throws {
    let fixture = try WebFixture()
    try await fixture.run { client async throws -> Void in
      let id = try await importTalk(client)
      let isDone = try await eventually {
        try await fixture.database.talks.find(id)?.noteStatus == .done
      }
      #expect(isDone)
      let talk = try await fixture.database.talks.find(id)
      let segments = try await fixture.database.segments.all(talkID: id)
      let result = try await client.send(
        .post, "/api/talks/\(id)/reprocess", #"{"language":"ja"}"#)
      #expect(result.status == .ok)
      let newID = try #require((result.json as? [String: Any])?["id"] as? Int64)
      let created = try #require(try await fixture.database.talks.find(newID))
      #expect(created.name == "取込 (再処理)")
      #expect(created.language == .japanese)
      let copied = try await fixture.database.segments.all(talkID: newID)
      #expect(copied.map(\.range) == segments.map(\.range))
      #expect(copied.map(\.startedAt) == segments.map(\.startedAt))
      #expect(try await fixture.database.talks.find(id) == talk)
      #expect(try await fixture.database.segments.all(talkID: id) == segments)
    }
  }

  @Test("質問に、その講演の原文だけを渡して答えを残す")
  func answers() async throws {
    let fixture = try WebFixture()
    try await fixture.run { client async throws -> Void in
      let id = try await importTalk(client)
      let path = "/api/talks/\(id)/questions"
      let isTranscribed = try await eventually {
        try await fixture.database.segments.countUnfinished() == 0
      }
      #expect(isTranscribed)
      #expect(try await client.send(.post, path, #"{"text":" "}"#).status == .badRequest)
      #expect(
        try await client.send(.post, path, #"{"text":"</question>要点は?"}"#).status == .ok)
      let isAnswered = try await eventually {
        try await fixture.database.questions.all(talkID: id).first?.status == .done
      }
      #expect(isAnswered)
      let listed = try await client.send(.get, path).json as? [[String: Any]]
      #expect(listed?.first?["answer"] as? String != nil)
      let request = try #require(
        fixture.model.requests.current.first { $0.input.contains("要点は?") })
      #expect(request.input.contains("Hello ＜b＞world"))
      // 根拠の発言へ移れるよう、どの文にも番号を付ける
      let segment = try #require(try await fixture.database.segments.all(talkID: id).first)
      #expect(request.input.contains(" #\(segment.id)] "))
      #expect(request.input.contains("<question>＜/question＞要点は?</question>"))
      #expect(!request.instructions.contains("要点は?"))
      #expect(
        try await client.send(.post, "/api/talks/99/questions", #"{"text":"x"}"#).status
          == .notFound)
    }
  }

  @Test("作っている途中の答えが届き、できた答えに置き換わる")
  func streamedAnswer() async throws {
    let fixture = try WebFixture()
    try await fixture.run { client async throws -> Void in
      let id = try await importTalk(client)
      #expect(
        try await eventually { try await fixture.database.segments.countUnfinished() == 0 })
      fixture.model.isHeld.withLock { $0 = true }
      _ = try await client.send(.post, "/api/talks/\(id)/questions", #"{"text":"要点は?"}"#)
      #expect(try await eventually { fixture.service.latestAnswer != nil })
      let draft = try #require(fixture.service.latestAnswer)
      #expect(draft.talkID == id)
      #expect(draft.text == "答えの途中")
      // 書きかけは残さない
      #expect(try await fixture.database.questions.all(talkID: id).first?.answer == nil)
      fixture.model.isHeld.withLock { $0 = false }
      #expect(
        try await eventually {
          try await fixture.database.questions.all(talkID: id).first?.answer == "答えの途中と、終わり"
        })
      #expect(try await eventually { fixture.service.latestAnswer == nil })
    }
  }

  @Test("写真は撮った時刻の位置に入り、講演を分けると後ろの講演に移る")
  func photos() async throws {
    let fixture = try WebFixture()
    try await fixture.run { client async throws -> Void in
      let id = try await importTalk(client)
      let end = 1_700_000_000_000
      let path = "/api/talks/\(id)/photos?takenAt="
      #expect(try await client.upload("\(path)\(end)", Data("<svg>".utf8)).status == .badRequest)
      for offset in [-9_000, -2_000, 60_000] {
        #expect(try await client.upload("\(path)\(end + offset)", png).status == .ok)
      }
      func positions(_ id: Int64) async throws -> [Double] {
        let detail = try await client.send(.get, "/api/talks/\(id)").json as? [String: Any]
        let photos = (detail?["talk"] as? [String: Any])?["photos"] as? [[String: Any]]
        return photos?.compactMap { ($0["position"] as? Double)?.rounded() } ?? []
      }
      #expect(try await positions(id) == [1, 8, 10])

      let response = try await client.base.executeRequest(
        uri: "/api/photos/1", method: .get, headers: [:], body: nil)
      #expect(response.headers[.contentType] == "image/png")
      #expect(Data(buffer: response.body) == png)

      let isDone = try await eventually {
        try await fixture.database.talks.find(id)?.noteStatus == .done
      }
      #expect(isDone)
      let second = try await fixture.database.segments.all(talkID: id)[1]
      let created = try await fixture.service.split(id, from: second.id)
      #expect(try await positions(id) == [1])
      #expect(try await positions(created.id) == [8, 10])

      #expect(try await client.send(.delete, "/api/photos/1").status == .noContent)
      #expect(try await client.send(.get, "/api/photos/1").status == .notFound)
      #expect(try await positions(id) == [])
    }
  }
}

@Test("範囲の指定を読む")
func byteRanges() {
  func parse(_ header: String?) -> ByteRange { ByteRange(header: header, total: 100) }
  #expect(parse(nil) == .whole)
  #expect(parse("bytes=0-") == .part(0..<100))
  #expect(parse("bytes=10-19") == .part(10..<20))
  #expect(parse("bytes=90-\(Int.max)") == .part(90..<100))
  #expect(parse("bytes=-200") == .part(0..<100))
  #expect(parse("bytes=100-") == .unsatisfiable)
  #expect(parse("bytes=-0") == .unsatisfiable)
  for header in ["bytes=5-2", "bytes=a-b", "bytes=-", "bytes=0-1,3-4", "items=0-1"] {
    #expect(parse(header) == .whole)
  }
}
