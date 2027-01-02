import Foundation

public struct Video: Equatable, Sendable {
  public enum State: Equatable, Sendable {
    /// まだ始まっていない配信。
    case upcoming
    /// 配信中。
    case live
    /// 動画か、終わった配信。
    case finished
  }

  public let title: String
  public let state: State
  /// 配信の始まりか、公開した時刻。分からなければnil。
  public let startedAt: Date?
  public let seconds: Double?

  public init(title: String, state: State, startedAt: Date?, seconds: Double?) {
    self.title = title
    self.state = state
    self.startedAt = startedAt
    self.seconds = seconds
  }
}

public enum VideoSiteError: Error, Equatable {
  /// 要るプログラムが入っていない。
  case notInstalled(String)
  /// 見つからないか、見る権利が無いか、つながらない。
  case unavailable
  /// 新しい版にできない。自分で行うときのコマンドを持つ。
  case notUpdated(String)
}

/// YouTube。
public protocol VideoSite: Sendable {
  func find(_ link: VideoLink) async throws -> Video
  /// 配信中のものを、最初から受け取れるか。
  func canPlayFromStart(_ link: VideoLink) async throws -> Bool
  /// 音だけをファイルに受け取る。前に途中で止まっていれば、その続きから受け取る。
  /// 失敗しても取り消されても、受け取った所までを残す。要らなくなったら `discardDownloads` を呼ぶ。
  /// 呼び出した処理が取り消されたら、すぐにやめる。
  func download(_ link: VideoLink, onProgress: @escaping @Sendable (Double?) -> Void) async throws
    -> URL
  /// 受け取ったものと、受け取りかけのもののうち、`links` のほかを消す。
  func discardDownloads(except links: [VideoLink])
  /// 使うプログラムの版。
  func version() async throws -> String
  /// 使うプログラムを新しい版にする。すでに新しければ、何も変えずに終わる。
  func update() async throws
}
