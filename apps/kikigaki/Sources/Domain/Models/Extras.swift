import Foundation

/// 講演の内容への質問と答え。
public struct Question: Identifiable, Equatable, Sendable {
  public let id: Int64
  public let talkID: Talk.ID
  public let text: String
  /// できるまではnil。答え直している間は、前の答え。
  public let answer: String?
  /// 途中で止めた答えか。1文字もできていなければ、`answer` はnil。
  public let isStopped: Bool
  /// 続けて聞けそうな質問の候補。
  public let suggestions: [String]
  public let createdAt: Date
  public let status: ProcessingStatus

  public init(
    id: Int64, talkID: Talk.ID, text: String, answer: String?, isStopped: Bool = false,
    suggestions: [String] = [], createdAt: Date, status: ProcessingStatus
  ) {
    self.id = id
    self.talkID = talkID
    self.text = text
    self.answer = answer
    self.isStopped = isStopped
    self.suggestions = suggestions
    self.createdAt = createdAt
    self.status = status
  }
}

/// スライドの写真。講演ではなく録音の位置に結び付け、講演を分けても正しい講演に出るようにする。
public struct Photo: Identifiable, Equatable, Sendable {
  public let id: Int64
  public let sessionID: Session.ID
  public let position: AudioPosition
  public let takenAt: Date
  /// photosフォルダの中のファイル名。
  public let file: String

  public init(
    id: Int64, sessionID: Session.ID, position: AudioPosition, takenAt: Date, file: String
  ) {
    self.id = id
    self.sessionID = sessionID
    self.position = position
    self.takenAt = takenAt
    self.file = file
  }
}

extension Talk {
  /// 録音の中の位置が、この講演のものか。
  public func contains(_ position: AudioPosition) -> Bool {
    start <= position && end.map { position < $0 } ?? true
  }
}

/// 受け付ける画像の形式。ファイル名ではなく中身で見分ける。
public enum ImageFormat: String, Sendable, CaseIterable {
  case jpeg = "jpg"
  case png
  case webp

  public init?(data: Data) {
    let head = [UInt8](data.prefix(12))
    if head.starts(with: [0xFF, 0xD8, 0xFF]) {
      self = .jpeg
    } else if head.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) {
      self = .png
    } else if head.count == 12, head.starts(with: Array("RIFF".utf8)),
      head[8...].elementsEqual("WEBP".utf8)
    {
      self = .webp
    } else {
      return nil
    }
  }

  public var fileExtension: String { rawValue }

  public var contentType: String {
    switch self {
    case .jpeg: "image/jpeg"
    case .png: "image/png"
    case .webp: "image/webp"
    }
  }
}
