import Foundation

/// 区間の日本語訳。
public struct Translation: Identifiable, Equatable, Sendable {
  public let id: Int64
  public let segmentID: Segment.ID
  /// 日本語の区間など、訳す必要が無ければnilのまま完了になる。
  public let text: String?
  public let model: String?
  public let status: ProcessingStatus
  public let failureCount: Int

  public init(
    id: Int64, segmentID: Segment.ID, text: String?, model: String?,
    status: ProcessingStatus, failureCount: Int
  ) {
    self.id = id
    self.segmentID = segmentID
    self.text = text
    self.model = model
    self.status = status
    self.failureCount = failureCount
  }
}

/// 翻訳とノートで書き方をそろえる用語。
public struct Term: Identifiable, Equatable, Sendable {
  public struct Content: Equatable, Sendable {
    /// 聞こえ方。
    public let heard: String
    /// 正しい書き方。
    public let written: String
    public let note: String

    /// 正しい書き方が空ならnil。聞こえ方が空なら、書き方と同じとみなす。
    public init?(heard: String, written: String, note: String) {
      let written = written.trimmingCharacters(in: .whitespacesAndNewlines)
      let heard = heard.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !written.isEmpty else { return nil }
      self.written = written
      self.heard = heard.isEmpty ? written : heard
      self.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
    }
  }

  public let id: Int64
  public let content: Content

  public init(id: Int64, content: Content) {
    self.id = id
    self.content = content
  }
}

/// ノートのうち、Claudeを1回呼んで作る部分。
public struct NotePart: Equatable, Sendable {
  /// 15分ぶんずつの番号。要点などは `summaryIndex`。
  public let index: Int
  public let content: String

  public static let summaryIndex = -1

  public init(index: Int, content: String) {
    self.index = index
    self.content = content
  }
}

/// 複数の講演のまとめ。
public struct Digest: Identifiable, Equatable, Sendable {
  public let id: Int64
  public let talkIDs: [Talk.ID]
  /// できるまではnil。
  public let body: String?
  public let createdAt: Date
  public let status: ProcessingStatus

  public init(
    id: Int64, talkIDs: [Talk.ID], body: String?, createdAt: Date, status: ProcessingStatus
  ) {
    self.id = id
    self.talkIDs = talkIDs
    self.body = body
    self.createdAt = createdAt
    self.status = status
  }
}
