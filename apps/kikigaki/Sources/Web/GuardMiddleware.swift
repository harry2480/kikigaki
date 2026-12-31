import Domain
import HTTPTypes
import Hummingbird

struct AppContext: RequestContext {
  var coreContext: CoreRequestContextStorage
  /// Mac自身のブラウザからの要求か。
  var isLocal = false

  init(source: Source) {
    coreContext = .init(source: source)
  }
}

/// すべての要求が本人からのものかを、処理の前に確かめる。
struct GuardMiddleware: RouterMiddleware {
  let port: Int
  let owner: @Sendable () -> String?

  func handle(
    _ request: Request, context: AppContext,
    next: (Request, AppContext) async throws -> Response
  ) async throws -> Response {
    let headers = request.headers
    func has(_ name: String) -> Bool {
      HTTPField.Name(name).map { headers[$0] != nil } ?? false
    }
    let decision = RequestGuard.decide(
      .init(
        changesState: ![.get, .head].contains(request.method),
        host: request.head.authority,
        origin: headers[.origin],
        tailscaleUser: HTTPField.Name("Tailscale-User-Login").flatMap { headers[$0] },
        isForwarded: ["X-Forwarded-For", "X-Forwarded-Host", "X-Forwarded-Proto", "Forwarded"]
          .contains(where: has),
        isFunnel: has("Tailscale-Funnel-Request")),
      port: port, owner: owner())

    var context = context
    var response: Response
    switch decision {
    case .denied(let reason):
      response = try errorResponse(.forbidden, Self.message(reason))
    case .local, .owner:
      context.isLocal = decision == .local
      response = try await next(request, context)
    }
    response.headers[.contentSecurityPolicy] =
      "default-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"
    response.headers[.xContentTypeOptions] = "nosniff"
    if let name = HTTPField.Name("Referrer-Policy") { response.headers[name] = "no-referrer" }
    // 別のサイトのページに、写真や音声を埋め込ませない
    if let name = HTTPField.Name("Cross-Origin-Resource-Policy") {
      response.headers[name] = "same-origin"
    }
    // 更新した画面がすぐ使われ、講演の文章がブラウザに残らないようにする
    response.headers[.cacheControl] =
      request.uri.path.hasPrefix("/api/") ? "no-store" : "no-cache"
    return response
  }

  private static func message(_ reason: RequestGuard.Reason) -> String {
    switch reason {
    case .funnel: "インターネットからは使えません"
    case .unknownHost: "この名前では開けません。http://127.0.0.1:8787 を開いてください"
    case .notOwner: "登録された本人だけが使えます。\(HostComputer.name)の点検の画面で本人を登録してください"
    case .foreignOrigin: "別のWebサイトからの操作は受け付けません"
    }
  }
}
