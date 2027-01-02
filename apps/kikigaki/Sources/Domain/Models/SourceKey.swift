import Foundation

/// 取り込んだ音の見分け。同じ音なら、いつも同じ値になる。元の音や話の中身は分からない。
public struct SourceKey: RawRepresentable, Hashable, Codable, Sendable {
  public let rawValue: String

  public init(rawValue: String) { self.rawValue = rawValue }

  /// 取り込む前のファイル。`digest` は、画面が大きさと中身の一部から求めたSHA-256。
  public init?(fileDigest digest: String) {
    guard digest.utf8.count == 64,
      digest.utf8.allSatisfy({
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0)
          || (UInt8(ascii: "a")...UInt8(ascii: "f")).contains($0)
      })
    else { return nil }
    rawValue = "file:\(digest)"
  }

  public init(_ link: VideoLink) { rawValue = "youtube:\(link.id)" }

  /// 録音した配信。途中からのことがあるので、同じ動画の取り込みは断らない。元の動画を開くためだけに使う。
  public init(broadcast link: VideoLink) { rawValue = "broadcast:\(link.id)" }

  /// この録音の、始まりから `seconds` の所の元の動画。YouTubeから取り込んだか録音したものでなければnil。
  public func videoURL(at seconds: Double) -> String? {
    let parts = rawValue.split(separator: ":", maxSplits: 1)
    guard parts.count == 2, let link = VideoLink(id: String(parts[1])) else { return nil }
    switch parts[0] {
    case "youtube": return seconds < 1 ? link.url : "\(link.url)&t=\(Int(seconds))s"
    // 途中から録った配信では、録音の位置と動画の位置が合わない
    case "broadcast": return link.url
    default: return nil
    }
  }

  /// 録音と同じ形に変えた音。全体に散らした所だけを読むので、長い録音でもすぐに求まる。
  public init(audioOf length: AudioPosition, read: (AudioRange) throws -> [Int16]) rethrows {
    let (spots, width): (Int64, Int64) = (64, 4_096)
    // FNV-1a。だます相手はいないので、部品を増やさずに済む短い計算を使う
    var hash: UInt64 = 0xcbf2_9ce4_8422_2325
    let last = max(0, length.frames - width)
    for start in Set((0..<spots).map { last * $0 / (spots - 1) }).sorted() {
      let end = min(start + width, length.frames)
      guard let range = AudioRange(start: .init(frames: start), end: .init(frames: end)) else {
        continue
      }
      for sample in try read(range) {
        let bits = UInt16(bitPattern: sample)
        for byte in [UInt8(truncatingIfNeeded: bits), UInt8(truncatingIfNeeded: bits >> 8)] {
          hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3
        }
      }
    }
    rawValue = "audio:\(length.frames):\(String(hash, radix: 16))"
  }
}

/// 前に取り込んだか、録音した音。講演を消した後も残る。
public struct KnownSource: Equatable, Sendable {
  public let key: SourceKey
  /// 取り込んだときの講演名。講演が残っていれば、今の講演名。
  public let name: String
  /// 取り込んだ日時。この仕組みより前の録音はnil。
  public let addedAt: Date?
  public let sessionID: Session.ID
  /// この音の講演。分けてあれば、分ける前の録音。消してあればnil。
  public let talkID: Talk.ID?

  public init(
    key: SourceKey, name: String, addedAt: Date?, sessionID: Session.ID, talkID: Talk.ID?
  ) {
    self.key = key
    self.name = name
    self.addedAt = addedAt
    self.sessionID = sessionID
    self.talkID = talkID
  }
}
