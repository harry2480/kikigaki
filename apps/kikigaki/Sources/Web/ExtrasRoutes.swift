import Application
import Domain
import Foundation
import HTTPTypes
import Hummingbird

/// 要求された範囲。`bytes=始まり-終わり` の1つだけを扱う。
enum ByteRange: Equatable {
  case whole
  case part(Range<Int>)
  case unsatisfiable

  init(header: String?, total: Int) {
    guard let header, header.hasPrefix("bytes=") else {
      self = .whole
      return
    }
    let ends = header.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
      .map { $0.trimmingCharacters(in: .whitespaces) }
    // 読み取れない指定は、無かったものとして全体を返す
    guard ends.count == 2 else {
      self = .whole
      return
    }
    switch (Int(ends[0]), Int(ends[1])) {
    case (let start?, let end) where ends[1].isEmpty || end != nil:
      if let end, end < start {
        self = .whole
      } else if start >= total {
        self = .unsatisfiable
      } else {
        self = .part(start..<min(total, end.map { $0 == .max ? $0 : $0 + 1 } ?? total))
      }
    case (nil, let length?) where ends[0].isEmpty:
      self = length == 0 ? .unsatisfiable : .part(max(0, total - length)..<total)
    default: self = .whole
    }
  }
}

/// 講演の音声を、1つのWAVファイルとして返す。6時間ぶんでも、要る所だけを少しずつ読む。
struct WAVResponse {
  private static let chunkFrames: Int64 = 65_536

  let audio: TalkAudio

  func make(range header: String?) -> Response {
    let dataBytes = Int(audio.range.end.frames - audio.range.start.frames) * WAVHeader.bytesPerFrame
    let total = WAVHeader.size + dataBytes
    var headers: HTTPFields = [.contentType: "audio/wav", .acceptRanges: "bytes"]
    let bytes: Range<Int>
    switch ByteRange(header: header, total: total) {
    case .unsatisfiable:
      headers[.contentRange] = "bytes */\(total)"
      return Response(status: .rangeNotSatisfiable, headers: headers)
    case .whole: bytes = 0..<total
    case .part(let range):
      bytes = range
      headers[.contentRange] = "bytes \(range.lowerBound)-\(range.upperBound - 1)/\(total)"
    }
    return Response(
      status: headers[.contentRange] == nil ? .ok : .partialContent, headers: headers,
      body: .init(contentLength: bytes.count) { writer in
        if bytes.lowerBound < WAVHeader.size {
          let end = min(bytes.upperBound, WAVHeader.size)
          try await writer.write(
            ByteBuffer(bytes: WAVHeader.make(dataBytes: dataBytes)[bytes.lowerBound..<end]))
        }
        var offset = max(0, bytes.lowerBound - WAVHeader.size)
        let end = bytes.upperBound - WAVHeader.size
        while offset < end {
          let data = try read(offset, end)
          try await writer.write(ByteBuffer(bytes: data))
          offset += data.count
        }
        try await writer.finish(nil)
      })
  }

  /// 標本の途中から始まる範囲も、標本ごとに読んでから切り出す。
  private func read(_ offset: Int, _ end: Int) throws -> Data {
    let first = Int64(offset / WAVHeader.bytesPerFrame)
    let last = min(
      first + Self.chunkFrames, Int64((end + WAVHeader.bytesPerFrame - 1) / WAVHeader.bytesPerFrame)
    )
    let base = audio.range.start.frames
    guard
      let range = AudioRange(start: .init(frames: base + first), end: .init(frames: base + last))
    else { throw AudioStoreError.incomplete }
    let data = try audio.read(range).map(\.littleEndian).withUnsafeBytes { Data($0) }
    let skipped = offset - Int(first) * WAVHeader.bytesPerFrame
    return Data(data.dropFirst(skipped).prefix(end - offset))
  }
}

/// 講演を後から使うための機能(F15)の受け付け。
struct ExtrasRoutes {
  static let photoLimit = 20_000_000
  static let importLimit: Int64 = 4_000_000_000

  let service: KikigakiService

  func add(to router: Router<AppContext>) {
    router.get("/api/talks/:id/questions") { [service] _, context in
      try json(try await service.questions(try id(context)).map(QuestionResponse.init))
    }
    router.post("/api/talks/:id/questions") { [service] request, context in
      struct Body: Decodable { let text: String }
      let body = try await request.decode(as: Body.self, context: context)
      return try json(QuestionResponse(try await service.ask(try id(context), body.text)))
    }
    router.get("/api/talks/:id/audio") { [service] request, context in
      // 音声はMacの外に出さない。登録された本人のスマホにも渡さない
      guard context.isLocal else {
        return try errorResponse(.forbidden, "音声はMacのブラウザでだけ再生できます")
      }
      return WAVResponse(audio: try await service.audio(try id(context)))
        .make(range: request.headers[.range])
    }
    router.post("/api/talks/:id/reprocess") { [service] request, context in
      struct Body: Decodable { let language: SpeechLanguage }
      let body = try await request.decode(as: Body.self, context: context)
      return try json(
        TalkResponse(try await service.reprocess(try id(context), language: body.language)))
    }
    router.post("/api/import") { [service] request, _ in try await importAudio(request, service) }
    router.post("/api/talks/:id/photos") { [service] request, context in
      let takenAt = try Self.date(request, "takenAt")
      var data = Data()
      for try await buffer in request.body {
        data.append(contentsOf: buffer.readableBytesView)
        guard data.count <= Self.photoLimit else {
          throw ServiceError.invalid("写真は1枚20MBまでです")
        }
      }
      return try json(
        PhotoResponse(try await service.addPhoto(try id(context), data, takenAt: takenAt)))
    }
    router.get("/api/photos/:id") { [service] _, context in
      let (data, format) = try await service.photo(try id(context))
      return Response(
        status: .ok, headers: [.contentType: format.contentType],
        body: .init(byteBuffer: ByteBuffer(bytes: data)))
    }
    router.delete("/api/photos/:id") { [service] _, context in
      try await service.deletePhoto(try id(context))
      return Response(status: .noContent)
    }
  }

  private func importAudio(_ request: Request, _ service: KikigakiService) async throws -> Response
  {
    let query = request.uri.queryParameters
    let name = query["name"].map(String.init) ?? ""
    guard name.count <= 200,
      let language = query["language"].flatMap({ SpeechLanguage(rawValue: String($0)) })
    else { throw ServiceError.invalid("講演名か言語が正しくありません") }
    let endedAt = try Self.date(request, "endedAt")
    guard let length = request.headers[.contentLength].flatMap({ Int64($0) }), length > 0,
      length <= Self.importLimit
    else { throw ServiceError.invalid("取り込めるファイルは4GBまでです") }

    let upload = try await service.makeUpload(
      fileName: query["file"].map(String.init) ?? "", bytes: length)
    defer { service.discardUpload(upload) }
    let file = try FileHandle(forWritingTo: upload)
    do {
      defer { try? file.close() }
      var received: Int64 = 0
      for try await buffer in request.body {
        received += Int64(buffer.readableBytes)
        guard received <= length else { throw ServiceError.invalid("ファイルの大きさが合いません") }
        try file.write(contentsOf: Data(buffer.readableBytesView))
      }
    }
    return try json(
      TalkResponse(
        try await service.importAudio(
          upload, .init(name: name, language: language), endedAt: endedAt)))
  }

  /// 1970年からのミリ秒。
  private static func date(_ request: Request, _ name: Substring) throws -> Date {
    guard let value = request.uri.queryParameters[name].flatMap({ Double($0) }), value.isFinite,
      (0..<1e14).contains(value)
    else { throw ServiceError.invalid("時刻が正しくありません") }
    return Date(timeIntervalSince1970: value / 1_000)
  }
}
