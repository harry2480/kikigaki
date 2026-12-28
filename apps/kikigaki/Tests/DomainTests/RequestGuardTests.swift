import Testing

@testable import Domain

@Suite("要求の確認")
struct RequestGuardTests {
  private let owner = "owner@example.com"
  private let remoteHost = "mac.tail0000.ts.net"

  private func decide(
    _ request: RequestGuard.Request, owner: String? = "owner@example.com"
  ) -> RequestGuard.Decision {
    RequestGuard.decide(request, port: 8787, owner: owner)
  }

  @Test("Mac自身のブラウザからは、読むことも操作もできる")
  func local() {
    #expect(decide(.init(changesState: false, host: "127.0.0.1:8787")) == .local)
    #expect(
      decide(
        .init(changesState: true, host: "localhost:8787", origin: "http://localhost:8787"))
        == .local)
  }

  @Test("別のサイトからの操作と、送り元の無い操作を拒む")
  func foreignOrigin() {
    for origin in [nil, "null", "https://evil.example", "http://127.0.0.1:9999"] {
      #expect(
        decide(.init(changesState: true, host: "127.0.0.1:8787", origin: origin))
          == .denied(.foreignOrigin))
    }
  }

  @Test("別の名前で127.0.0.1に届いた要求を拒む")
  func rebinding() {
    #expect(
      decide(
        .init(changesState: true, host: "evil.example:8787", origin: "http://evil.example:8787"))
        == .denied(.unknownHost))
    #expect(decide(.init(changesState: false, host: nil)) == .denied(.unknownHost))
  }

  @Test("Tailscale経由では、登録した本人だけを通す")
  func tailscale() {
    func request(_ user: String?, origin: String? = nil) -> RequestGuard.Request {
      .init(
        changesState: origin != nil, host: remoteHost, origin: origin, tailscaleUser: user,
        isForwarded: true)
    }
    #expect(decide(request("Owner@example.com")) == .owner)
    #expect(decide(request(owner, origin: "https://\(remoteHost)")) == .owner)
    #expect(decide(request(owner, origin: "https://evil.example")) == .denied(.foreignOrigin))
    #expect(decide(request("other@example.com")) == .denied(.notOwner))
    // タグ付きの端末など、利用者名の無い要求
    #expect(decide(request(nil)) == .denied(.notOwner))
    #expect(decide(request(owner), owner: nil) == .denied(.notOwner))
    #expect(decide(request(""), owner: "") == .denied(.notOwner))
  }

  @Test("中継された要求は、Hostを偽ってもMac自身とみなさない")
  func forwardedAsLocal() {
    #expect(
      decide(.init(changesState: false, host: "127.0.0.1:8787", isForwarded: true))
        == .denied(.notOwner))
  }

  @Test("Funnelからの要求は、本人の名前があっても拒む")
  func funnel() {
    #expect(
      decide(
        .init(
          changesState: false, host: remoteHost, tailscaleUser: owner, isForwarded: true,
          isFunnel: true)) == .denied(.funnel))
  }
}
