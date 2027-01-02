import Application
import Domain
import Foundation
import HTTPTypes
import Hummingbird
import Logging

/// 画面を配り、画面からの操作を受ける。Macの中からだけつながる。
public struct WebServer: Sendable {
  public static let defaultPort = 8787

  private let service: KikigakiService
  private let port: Int
  private let publicDirectory: URL

  public init(
    service: KikigakiService, port: Int = WebServer.defaultPort, publicDirectory: URL? = nil
  ) {
    self.service = service
    self.port = port
    self.publicDirectory = publicDirectory ?? Self.bundledPublicDirectory()
  }

  /// .appではResourcesの中、Windows版ではexeの隣、開発中はSwiftPMが置いた場所。
  private static func bundledPublicDirectory() -> URL {
    let folders = [
      Bundle.main.resourceURL, Bundle.main.executableURL?.deletingLastPathComponent(),
    ]
    for url in folders.compactMap({ $0?.appendingPathComponent("Public") })
    where FileManager.default.fileExists(atPath: url.appendingPathComponent("index.html").path) {
      return url
    }
    // Swiftの版によって、bundleの直下かContents/Resourcesに入る
    return (Bundle.module.resourceURL ?? Bundle.module.bundleURL).appendingPathComponent("Public")
  }

  /// 取り消されるまで動き続ける。受け付け番号が使われていれば失敗する。
  public func run(onStart: @escaping @Sendable () async -> Void = {}) async throws {
    var logger = Logger(label: "kikigaki.web")
    // 要求の内容を記録しない
    logger.logLevel = .error
    let application = Application(
      router: makeRouter(),
      configuration: .init(address: .hostname("127.0.0.1", port: port), serverName: nil),
      onServerRunning: { _ in await onStart() },
      logger: logger)
    try await application.run()
  }

  func makeRouter() -> Router<AppContext> {
    let router = Router(context: AppContext.self)
    router.add(middleware: GuardMiddleware(port: port, owner: { [service] in service.owner }))
    router.add(middleware: ErrorMiddleware())
    let files = PublicFiles(publicDirectory)
    router.add(
      middleware: FileMiddleware(
        fileProvider: files, searchForIndexHtml: true))
    addStateRoutes(router, pageVersion: files.version)
    addRecordRoutes(router)
    addTalkRoutes(router)
    addTermRoutes(router)
    ExtrasRoutes(service: service).add(to: router)
    return router
  }

  // MARK: 状態

  private func addStateRoutes(_ router: Router<AppContext>, pageVersion: String) {
    router.get("/api/state") { [service] _, context in
      // 読んでいる間の変化を落とさないよう、番号を先に取る
      let cursor = await service.cursor
      return try json(
        StateResponse(
          cursor: cursor, live: LiveResponse(await service.live()),
          sources: await service.sources(),
          languages: SpeechLanguage.allCases.map { .init(id: $0, label: $0.label) },
          checks: await service.preflightItems().map(StateResponse.Check.init),
          isOwnerRegistered: service.owner != nil, isLocal: context.isLocal,
          pageVersion: pageVersion))
    }
    router.post("/api/check") { [service] request, context in
      struct Body: Decodable { let source: String }
      struct Level: Encodable { let level: Int }
      let body = try await request.decode(as: Body.self, context: context)
      return try json(Level(level: Int(try await service.sourceLevel(body.source))))
    }
    router.post("/api/owner") { [service] _, context in
      // 外からは、登録された本人でも登録を変えられない
      guard context.isLocal else {
        return try errorResponse(.forbidden, "本人の登録は\(HostComputer.name)のブラウザでだけできます")
      }
      try await service.registerOwner()
      return Response(status: .noContent)
    }
    router.get("/events") { [service] request, _ in
      let cursor =
        HTTPField.Name("Last-Event-ID").flatMap { request.headers[$0] }
        ?? request.uri.queryParameters["after"].map(String.init) ?? ""
      return Response(
        status: .ok, headers: [.contentType: "text/event-stream"],
        body: .init { writer in
          try await EventStream(service: service, cursor: cursor).write(to: &writer)
        })
    }
  }

  // MARK: 録音

  private struct TalkBody: Decodable {
    let name: String
    let language: SpeechLanguage

    func info() throws -> TalkInfo {
      guard name.count <= 200 else { throw ServiceError.invalid("講演名は200文字までです") }
      return TalkInfo(name: name, language: language)
    }
  }

  private func addRecordRoutes(_ router: Router<AppContext>) {
    let record = router.group("/api/record")
    let live: @Sendable () async throws -> Response = { [service] in
      try json(LiveResponse(await service.live()))
    }
    record.post("start") { [service] request, context in
      struct Body: Decodable {
        let name: String
        let language: SpeechLanguage
        let source: String
      }
      let body = try await request.decode(as: Body.self, context: context)
      try await service.start(
        TalkBody(name: body.name, language: body.language).info(), sourceID: body.source)
      return try await live()
    }
    record.post("pause") { [service] _, _ in
      try await service.pause()
      return try await live()
    }
    record.post("resume") { [service] _, _ in
      try await service.resume()
      return try await live()
    }
    // 「次の講演」を押した位置。名前を入れている間に録音が進んでも、押した時刻で区切る
    struct Mark: Codable { let mark: Int64 }
    record.post("mark") { [service] _, _ in
      try json(Mark(mark: try await service.mark().frames))
    }
    record.post("unmark") { [service] request, context in
      let body = try await request.decode(as: Mark.self, context: context)
      await service.unmark(AudioPosition(frames: body.mark))
      return Response(status: .noContent)
    }
    record.post("next") { [service] request, context in
      struct Body: Decodable {
        let name: String
        let language: SpeechLanguage
        /// 省けば、届いた時刻で区切る。
        let mark: Int64?
      }
      let body = try await request.decode(as: Body.self, context: context)
      try await service.next(
        TalkBody(name: body.name, language: body.language).info(),
        at: body.mark.map(AudioPosition.init(frames:)))
      return try await live()
    }
    record.post("stop") { [service] _, _ in
      try await service.stop()
      return try await live()
    }
    router.post("/api/suspend") { [service] request, context in
      struct Body: Decodable { let suspended: Bool }
      await service.setSuspended(
        try await request.decode(as: Body.self, context: context).suspended)
      return try await live()
    }
  }

  // MARK: 講演

  private func addTalkRoutes(_ router: Router<AppContext>) {
    router.get("/api/talks") { [service] _, _ in
      try json(try await service.talks().map { TalkResponse($0) })
    }
    router.get("/api/talks/:id") { [service] _, context in
      try json(TalkDetailResponse(try await service.talk(try id(context))))
    }
    router.patch("/api/talks/:id") { [service] request, context in
      let id = try id(context)
      try await service.rename(
        id, try await request.decode(as: TalkBody.self, context: context).info())
      return try json(TalkDetailResponse(try await service.talk(id)))
    }
    router.post("/api/talks/delete") { [service] request, context in
      struct Body: Decodable { let talkIds: Set<Int64> }
      try await service.deleteTalks(
        try await request.decode(as: Body.self, context: context).talkIds)
      return Response(status: .noContent)
    }
    router.post("/api/talks/:id/retry") { [service] request, context in
      struct Body: Decodable {
        /// trueならノートを最初から作り直す。falseなら失敗した分だけをやり直す。
        let remake: Bool
      }
      let id = try id(context)
      if try await request.decode(as: Body.self, context: context).remake {
        try await service.remakeNote(id)
      } else {
        try await service.retry(id)
      }
      return Response(status: .noContent)
    }
    router.post("/api/talks/:id/split") { [service] request, context in
      struct Body: Decodable { let segmentId: Int64 }
      let body = try await request.decode(as: Body.self, context: context)
      return try json(
        TalkResponse(try await service.split(try id(context), from: body.segmentId)))
    }
    router.post("/api/talks/:id/speakers") { [service] _, context in
      try await service.identifySpeakers(try id(context))
      return Response(status: .noContent)
    }
    router.patch("/api/talks/:id/speakers/:number") { [service] request, context in
      struct Body: Decodable {
        /// 空なら、初めの名前に戻す。
        let name: String
      }
      let body = try await request.decode(as: Body.self, context: context)
      try await service.renameSpeaker(
        try context.parameters.require("number", as: Int.self), of: try id(context),
        name: body.name)
      return Response(status: .noContent)
    }
    router.patch("/api/segments/:id") { [service] request, context in
      struct Body: Decodable {
        /// 省けば、機械が文字にした文に戻す。
        let text: String?
        /// 直し始めたときの文。
        let base: String
      }
      let body = try await request.decode(as: Body.self, context: context)
      try await service.edit(try id(context), text: body.text, base: body.base)
      return Response(status: .noContent)
    }
    router.delete("/api/segments/:id") { [service] request, context in
      struct Body: Decodable {
        /// 消すときに見えていた文。
        let base: String
      }
      let body = try await request.decode(as: Body.self, context: context)
      try await service.remove(try id(context), base: body.base)
      return Response(status: .noContent)
    }
    router.post("/api/talks/:id/doubts") { [service] _, context in
      try await service.findDoubts(try id(context))
      return Response(status: .noContent)
    }
    router.post("/api/talks/:id/doubts/undo") { [service] request, context in
      struct Body: Decodable {
        let ids: [Int64]
      }
      struct Result: Encodable {
        let undone: Int
      }
      let body = try await request.decode(as: Body.self, context: context)
      return try json(Result(undone: try await service.undoFixes(try id(context), Set(body.ids))))
    }
    router.patch("/api/talks/:id/segments") { [service] request, context in
      struct Body: Decodable {
        struct Edit: Decodable {
          let id: Int64
          /// 省けば、機械が文字にした文に戻す。
          let text: String?
          /// 直し始めたときの文。
          let base: String
        }
        let edits: [Edit]
        /// 確かめ終えた印を付ける、怪しい所。
        let checked: Set<Int64>
        /// 印を外す、怪しい所。
        let reopened: Set<Int64>
      }
      let body = try await request.decode(as: Body.self, context: context)
      try await service.change(
        try id(context),
        .init(
          edits: body.edits.map { .init(segmentID: $0.id, text: $0.text, base: $0.base) },
          checked: body.checked, reopened: body.reopened))
      return Response(status: .noContent)
    }
    router.get("/api/digests") { [service] _, _ in
      try json(try await service.digests().map(DigestResponse.init))
    }
    router.post("/api/digests") { [service] request, context in
      struct Body: Decodable { let talkIds: [Int64] }
      let body = try await request.decode(as: Body.self, context: context)
      return try json(DigestResponse(try await service.createDigest(body.talkIds)))
    }
  }

  // MARK: 用語

  private struct TermBody: Decodable {
    let heard: String
    let written: String
    let note: String

    func content() throws -> Term.Content {
      guard let content = Term.Content(heard: heard, written: written, note: note) else {
        throw ServiceError.invalid("正しい書き方を入れてください")
      }
      return content
    }
  }

  private func addTermRoutes(_ router: Router<AppContext>) {
    router.get("/api/terms") { [service] _, _ in
      try json(try await service.terms().map(TermResponse.init))
    }
    router.post("/api/terms") { [service] request, context in
      let body = try await request.decode(as: TermBody.self, context: context)
      return try json(TermResponse(try await service.createTerm(try body.content())))
    }
    router.patch("/api/terms/:id") { [service] request, context in
      let body = try await request.decode(as: TermBody.self, context: context)
      try await service.updateTerm(try id(context), try body.content())
      return Response(status: .noContent)
    }
    router.delete("/api/terms/:id") { [service] _, context in
      try await service.deleteTerm(try id(context))
      return Response(status: .noContent)
    }
  }
}

func id(_ context: AppContext) throws -> Int64 {
  try context.parameters.require("id", as: Int64.self)
}

func encode(_ value: some Encodable) throws -> Data {
  let encoder = JSONEncoder()
  encoder.dateEncodingStrategy = .iso8601
  encoder.outputFormatting = .withoutEscapingSlashes
  return try encoder.encode(value)
}

func json(_ value: some Encodable, status: HTTPResponse.Status = .ok) throws -> Response {
  Response(
    status: status, headers: [.contentType: "application/json; charset=utf-8"],
    body: .init(byteBuffer: ByteBuffer(bytes: try encode(value))))
}

struct ErrorResponse: Encodable {
  let message: String
}

func errorResponse(_ status: HTTPResponse.Status, _ message: String) throws -> Response {
  try json(ErrorResponse(message: message), status: status)
}
