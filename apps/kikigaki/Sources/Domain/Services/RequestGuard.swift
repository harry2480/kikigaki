/// 要求が本人の操作かを確かめる。
///
/// アプリは127.0.0.1だけで受けるので、届くのはMacの中からの要求か、Tailscale Serveが中継した要求。
/// Serveは中継した要求に必ず印を付け、外から来た同じ名前の印は捨てる。
public enum RequestGuard {
  public struct Request: Sendable {
    public var changesState: Bool
    public var host: String?
    public var origin: String?
    /// Tailscale Serveが付ける利用者名。
    public var tailscaleUser: String?
    /// 中継された印(X-Forwarded-Forなど)があるか。
    public var isForwarded: Bool
    /// Funnel(インターネットへの公開)を通ってきた印。
    public var isFunnel: Bool

    public init(
      changesState: Bool, host: String?, origin: String? = nil, tailscaleUser: String? = nil,
      isForwarded: Bool = false, isFunnel: Bool = false
    ) {
      self.changesState = changesState
      self.host = host
      self.origin = origin
      self.tailscaleUser = tailscaleUser
      self.isForwarded = isForwarded
      self.isFunnel = isFunnel
    }
  }

  public enum Decision: Equatable, Sendable {
    /// Mac自身のブラウザ。
    case local
    /// Tailscale経由の本人。
    case owner
    case denied(Reason)
  }

  public enum Reason: String, Sendable {
    case funnel
    case unknownHost
    case notOwner
    case foreignOrigin
  }

  /// - Parameter owner: 初回の設定で登録した利用者名。未登録ならnilで、外からは使えない。
  public static func decide(_ request: Request, port: Int, owner: String?) -> Decision {
    guard !request.isFunnel else { return .denied(.funnel) }
    guard let host = request.host?.lowercased() else { return .denied(.unknownHost) }

    let isRemote = request.isForwarded || request.tailscaleUser != nil
    if isRemote {
      guard let owner, let user = request.tailscaleUser, !owner.isEmpty,
        user.lowercased() == owner.lowercased()
      else { return .denied(.notOwner) }
    } else {
      // 別のサイトの名前を127.0.0.1に向ける攻撃(DNSリバインディング)を防ぐ
      guard ["127.0.0.1:\(port)", "localhost:\(port)"].contains(host) else {
        return .denied(.unknownHost)
      }
    }

    // ブラウザは、状態を変える要求に必ず送り元を付ける
    if request.changesState || request.origin != nil {
      let expected = (isRemote ? "https://" : "http://") + host
      guard request.origin?.lowercased() == expected else { return .denied(.foreignOrigin) }
    }
    return isRemote ? .owner : .local
  }
}
