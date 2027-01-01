/// 1つの録音に入った、複数の講演を分ける作業の状態。
public enum DivisionStatus: String, Sendable, Codable, CaseIterable {
  case pending
  case processing
  /// 候補ができ、本人が確かめるのを待っている。
  case done
  case failed
  /// 分けた。元の講演は、戻せるように残してある。
  case applied
}

/// 録音の中の、1つの講演の範囲。
public struct DivisionPart: Equatable, Sendable, Codable {
  public let first: Segment.ID
  /// この文も含む。
  public let last: Segment.ID
  public let name: String
  /// 同じ講演が、もう一度入っている。
  public let isRepeated: Bool
  /// 区切りに自信があるか。
  public let isSure: Bool

  public init(
    first: Segment.ID, last: Segment.ID, name: String, isRepeated: Bool = false,
    isSure: Bool = true
  ) {
    self.first = first
    self.last = last
    self.name = name
    self.isRepeated = isRepeated
    self.isSure = isSure
  }
}
