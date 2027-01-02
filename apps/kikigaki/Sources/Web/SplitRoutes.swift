import Application
import Domain
import Hummingbird

extension ExtrasRoutes {
  /// 文を分ける操作と、話者の付け直し。位置はどれも、音声ファイルの中の秒。
  func addSplitRoutes(_ router: Router<AppContext>) {
    struct Place: Codable { let at: Double }

    router.get("/api/segments/:id/quiet") { [service] request, context in
      let position = try Self.position(
        request.uri.queryParameters["at"].flatMap { Double($0) })
      return try json(
        Place(at: try await service.quietPoint(in: try id(context), near: position).seconds))
    }
    router.post("/api/segments/:id/split") { [service] request, context in
      struct Body: Decodable {
        /// 前に残す文。今の文の初めの部分。
        let first: String
        /// 分けるときに見えていた文。
        let base: String
        let at: Double
      }
      struct Answer: Encodable { let id: Int64 }
      let body = try await request.decode(as: Body.self, context: context)
      let second = try await service.cut(
        try id(context), first: body.first, base: body.base, at: try Self.position(body.at))
      return try json(Answer(id: second.id))
    }
    router.patch("/api/segments/:id/start") { [service] request, context in
      let body = try await request.decode(as: Place.self, context: context)
      try await service.moveStart(of: try id(context), to: try Self.position(body.at))
      return Response(status: .noContent)
    }
    router.post("/api/segments/:id/join") { [service] _, context in
      try await service.joinToPrevious(try id(context))
      return Response(status: .noContent)
    }
    router.put("/api/talks/:id/segments/speaker") { [service] request, context in
      struct Body: Decodable {
        let segmentIds: [Int64]
        /// 今いる話者の番号。省けば `name` の話者を使う。
        let number: Int?
        let name: String?
      }
      let body = try await request.decode(as: Body.self, context: context)
      try await service.assign(
        body.number.map(SpeakerChoice.known) ?? .named(body.name ?? ""), to: body.segmentIds,
        of: try id(context))
      return Response(status: .noContent)
    }
  }

  private static func position(_ seconds: Double?) throws -> AudioPosition {
    guard let seconds, (0..<1e7).contains(seconds) else {
      throw ServiceError.invalid("音声の位置が正しくありません")
    }
    return .init(seconds: seconds)
  }
}
