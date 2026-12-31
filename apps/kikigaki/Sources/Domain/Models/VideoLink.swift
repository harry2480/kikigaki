import Foundation

/// YouTubeの1つの動画か配信。
///
/// 入力からは動画の番号だけを取り出し、URLは作り直す。ほかの場所へつながせたり、
/// 呼び出すプログラムへの指定を紛れ込ませたりできないようにする。
public struct VideoLink: Equatable, Sendable {
  public let id: String

  public var url: String { "https://www.youtube.com/watch?v=\(id)" }

  public init?(id: String) {
    let isValid = id.utf8.count == 11 && id.utf8.allSatisfy(Self.isAllowed)
    guard isValid else { return nil }
    self.id = id
  }

  /// 画面に貼られたURL。
  public init?(_ text: String) {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let parts = URLComponents(string: text.contains("://") ? text : "https://\(text)"),
      ["https", "http"].contains(parts.scheme?.lowercased()), let host = parts.host?.lowercased()
    else { return nil }
    let path = parts.path.split(separator: "/").map(String.init)
    let id: String?
    switch host {
    case "youtu.be": id = path.first
    case "youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com":
      if path == ["watch"] {
        id = parts.queryItems?.first { $0.name == "v" }?.value
      } else {
        id = path.count == 2 && ["live", "shorts", "embed"].contains(path[0]) ? path[1] : nil
      }
    default: id = nil
    }
    guard let id else { return nil }
    self.init(id: id)
  }

  private static func isAllowed(_ byte: UInt8) -> Bool {
    switch byte {
    case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
      UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"), UInt8(ascii: "_"):
      true
    default: false
    }
  }
}
