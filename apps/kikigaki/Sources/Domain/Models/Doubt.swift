/// 聞き取りを誤っていそうな所。1つの文の中の、1つの語句。
public struct Doubt: Identifiable, Equatable, Sendable {
  public struct Content: Equatable, Sendable {
    public let segmentID: Segment.ID
    /// 誤っていそうな語句。見つけたときの文にそのまま出てくる。
    public let phrase: String
    /// 正しいと思われる語句。確かな順。見当が付かなければ空。
    public let candidates: [String]
    public let reason: String

    public init(segmentID: Segment.ID, phrase: String, candidates: [String], reason: String) {
      self.segmentID = segmentID
      self.phrase = phrase
      self.candidates = candidates
      self.reason = reason
    }
  }

  public let id: Int64
  public let content: Content
  /// 直したか、本人がこのままでよいと決めた。
  public let isChecked: Bool
  /// 確実だったので、アプリが自動で直した。本人が戻すとfalseになる。
  public let isAutomatic: Bool

  public init(id: Int64, content: Content, isChecked: Bool, isAutomatic: Bool = false) {
    self.id = id
    self.content = content
    self.isChecked = isChecked
    self.isAutomatic = isAutomatic
  }
}

/// 1つの講演の、いくつかの文を一度に直し、確かめた印を付け外しする。
public struct TranscriptChange: Equatable, Sendable {
  public struct Edit: Equatable, Sendable {
    public let segmentID: Segment.ID
    /// nilなら、機械が文字にした文に戻す。
    public let text: String?
    /// 直し始めたときの文。
    public let base: String

    public init(segmentID: Segment.ID, text: String?, base: String) {
      self.segmentID = segmentID
      self.text = text
      self.base = base
    }
  }

  public let edits: [Edit]
  public let checked: Set<Doubt.ID>
  public let reopened: Set<Doubt.ID>

  public init(edits: [Edit], checked: Set<Doubt.ID> = [], reopened: Set<Doubt.ID> = []) {
    self.edits = edits
    self.checked = checked
    self.reopened = reopened
  }
}
