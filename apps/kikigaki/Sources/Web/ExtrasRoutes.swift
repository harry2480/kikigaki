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
  /// 4Kの動画で数時間分。空き容量は、受け取る前に別に確かめる。
  static let importLimit: Int64 = 100_000_000_000
  /// 1つの講演につなげるファイルの数。
  static let importFileLimit = 100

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
    router.delete("/api/talks/:id/questions") { [service] _, context in
      try await service.clearQuestions(try id(context))
      return Response(status: .noContent)
    }
    router.post("/api/questions/:id/stop") { [service] _, context in
      try json(QuestionResponse(try await service.stopQuestion(try id(context))))
    }
    router.post("/api/questions/:id/redo") { [service] _, context in
      try json(QuestionResponse(try await service.redoQuestion(try id(context))))
    }
    router.patch("/api/questions/:id") { [service] request, context in
      struct Body: Decodable { let text: String }
      let body = try await request.decode(as: Body.self, context: context)
      return try json(
        QuestionResponse(try await service.rewriteQuestion(try id(context), body.text)))
    }
    router.get("/api/talks/:id/audio") { [service] request, context in
      // 講演全体の音声はMacの外に出さない。登録された本人のスマホにも渡さない
      guard context.isLocal else {
        return try errorResponse(.forbidden, "講演全体の音声は、\(HostComputer.name)のブラウザでだけ使えます")
      }
      return WAVResponse(audio: try await service.audio(try id(context)))
        .make(range: request.headers[.range])
    }
    // 登録された本人のスマホにも渡す。1つの文の短い音に限る
    router.get("/api/talks/:id/clip") { [service] request, context in
      guard let seconds = request.uri.queryParameters["at"].flatMap({ Double($0) }),
        (0..<1e7).contains(seconds)
      else { throw ServiceError.invalid("音声の位置が正しくありません") }
      return WAVResponse(
        audio: try await service.clip(try id(context), at: .init(seconds: seconds))
      ).make(range: request.headers[.range])
    }
    router.post("/api/talks/:id/reprocess") { [service] request, context in
      struct Body: Decodable { let language: SpeechLanguage }
      let body = try await request.decode(as: Body.self, context: context)
      return try json(
        TalkResponse(try await service.reprocess(try id(context), language: body.language)))
    }
    addDivisionRoutes(router)
    addSplitRoutes(router)
    router.post("/api/import") { [service] request, _ in try await importAudio(request, service) }
    router.post("/api/import/known") { [service] request, context in
      struct Body: Decodable { let key: String }
      struct Answer: Encodable { let known: KnownSourceResponse? }
      let body = try await request.decode(as: Body.self, context: context)
      guard let key = SourceKey(fileDigest: body.key) else {
        throw ServiceError.invalid("ファイルの見分けが正しくありません")
      }
      let known = try await service.knownSources([key]).first
      return try json(Answer(known: known.map(KnownSourceResponse.init)))
    }
    router.post("/api/videos") { [service] request, context in
      struct Body: Decodable {
        let url: String
        let name: String
        let language: SpeechLanguage
        let fromStart: Bool?
        /// 終わった動画に、複数の講演が入っている。
        let manyTalks: Bool?
        /// 取り込み済みの動画でも、もう一度取り込む。
        let again: Bool?
      }
      struct Answer: Encodable { let started: VideoStart }
      let body = try await request.decode(as: Body.self, context: context)
      guard body.name.count <= 200 else { throw ServiceError.invalid("講演名が長すぎます") }
      return try json(
        Answer(
          started: try await service.openVideo(
            body.url, .init(name: body.name, language: body.language),
            isFromStart: body.fromStart ?? false, hasManyTalks: body.manyTalks ?? false,
            isAgain: body.again ?? false)))
    }
    router.post("/api/videos/info") { [service] request, context in
      struct Body: Decodable { let url: String }
      let body = try await request.decode(as: Body.self, context: context)
      let video = try await service.findVideo(body.url)
      return try json(VideoInfoResponse(video, known: try await service.knownVideo(body.url)))
    }
    router.delete("/api/videos/:id") { [service] _, context in
      await service.cancelVideo(try id(context))
      return Response(status: .noContent)
    }
    router.get("/api/videos/tool") { [service] _, _ in
      try json(VideoToolResponse(await service.videoTool()))
    }
    router.post("/api/videos/tool") { [service] _, _ in
      try await service.updateVideoTool()
      return Response(status: .accepted)
    }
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

  /// 1つの録音に入った、複数の講演を分ける。
  private func addDivisionRoutes(_ router: Router<AppContext>) {
    router.post("/api/talks/:id/division") { [service] _, context in
      try await service.findDivision(try id(context))
      return Response(status: .noContent)
    }
    router.delete("/api/talks/:id/division") { [service] _, context in
      try await service.dismissDivision(try id(context))
      return Response(status: .noContent)
    }
    router.put("/api/talks/:id/division") { [service] request, context in
      struct Body: Decodable {
        struct Part: Decodable {
          let first: Int64
          let last: Int64
          let name: String
        }
        let parts: [Part]
      }
      let body = try await request.decode(as: Body.self, context: context)
      let created = try await service.divide(
        try id(context),
        into: body.parts.map { .init(first: $0.first, last: $0.last, name: $0.name) })
      return try json(created.map { TalkResponse($0) })
    }
    router.post("/api/talks/:id/division/undo") { [service] _, context in
      try await service.undoDivision(try id(context))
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
    guard let length = request.headers[.contentLength].flatMap({ Int64($0) }), length > 0 else {
      throw ServiceError.invalid("ファイルが空です")
    }
    guard length <= Self.importLimit else {
      throw ServiceError.invalid("1つの講演に取り込めるのは、合わせて100GBまでです")
    }
    // 1つの講演が複数のファイルに分かれていれば、本文に続けて入っている
    let names = query.getAll("file")
    let sizes = try query["sizes"].map { try Self.sizes($0, total: length) } ?? [length]
    guard sizes.count == max(names.count, 1) else {
      throw ServiceError.invalid("ファイルの数が合いません")
    }

    // 画面が求められないこともあるので、無くても取り込む
    let keys = query.getAll("key").compactMap { SourceKey(fileDigest: String($0)) }
    let isAgain = query["again"] == "true"

    var uploads: [URL] = []
    do {
      for index in sizes.indices {
        uploads.append(
          try await service.makeUpload(
            fileName: names.isEmpty ? "" : String(names[index]), bytes: length))
      }
      try await Self.receive(request.body, into: Array(zip(uploads, sizes)))
    } catch {
      uploads.forEach(service.discardUpload)
      throw error
    }
    return try json(
      TalkResponse(
        try await service.importAudio(
          uploads, .init(name: name, language: language), firstEndedAt: endedAt,
          hasManyTalks: query["manyTalks"] == "true", keys: keys, isAgain: isAgain)))
  }

  private static func sizes(_ text: Substring, total: Int64) throws -> [Int64] {
    let parts = text.split(separator: ",", omittingEmptySubsequences: false)
    let sizes = parts.compactMap { Int64($0) }
    guard parts.count <= importFileLimit, sizes.count == parts.count,
      sizes.allSatisfy({ (1...total).contains($0) }), sizes.reduce(0, +) == total
    else { throw ServiceError.invalid("空のファイルがあるか、ファイルの大きさが合いません") }
    return sizes
  }

  /// 続けて届く中身を、決まった大きさごとに別のファイルへ書く。
  private static func receive(_ body: RequestBody, into files: [(url: URL, size: Int64)])
    async throws
  {
    var index = 0
    var file = try FileHandle(forWritingTo: files[0].url)
    defer { try? file.close() }
    var rest = files[0].size
    for try await buffer in body {
      var data = Data(buffer.readableBytesView)
      while !data.isEmpty {
        if rest == 0 {
          index += 1
          guard index < files.count else { throw ServiceError.invalid("ファイルの大きさが合いません") }
          try file.close()
          file = try FileHandle(forWritingTo: files[index].url)
          rest = files[index].size
        }
        let part = data.prefix(Int(min(rest, Int64(data.count))))
        try file.write(contentsOf: part)
        rest -= Int64(part.count)
        data = data.dropFirst(part.count)
      }
    }
    guard index == files.count - 1, rest == 0 else {
      throw ServiceError.invalid("ファイルの大きさが合いません")
    }
  }

  /// 1970年からのミリ秒。
  private static func date(_ request: Request, _ name: Substring) throws -> Date {
    guard let value = request.uri.queryParameters[name].flatMap({ Double($0) }), value.isFinite,
      (0..<1e14).contains(value)
    else { throw ServiceError.invalid("時刻が正しくありません") }
    return Date(timeIntervalSince1970: value / 1_000)
  }
}
