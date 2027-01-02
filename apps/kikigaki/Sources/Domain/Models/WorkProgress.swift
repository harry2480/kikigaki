/// 1つの講演の、ある処理の進み具合。
public struct WorkProgress: Equatable, Sendable {
  public enum Kind: String, Sendable, Codable, CaseIterable {
    case transcription
    case translation
    case speakers
    case division
    case doubts
    case note
  }

  public let talkID: Talk.ID
  public let kind: Kind
  /// 終わった数。失敗してやり直さないものも含む。
  public let done: Int
  public let total: Int

  public init(talkID: Talk.ID, kind: Kind, done: Int, total: Int) {
    self.talkID = talkID
    self.kind = kind
    self.done = done
    self.total = total
  }

  public var unfinished: Int { total - done }
}
