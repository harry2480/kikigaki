import Foundation

public struct LanguageModelRequest: Sendable {
  public enum Model: String, Sendable {
    /// 会場の翻訳。
    case haiku
    /// 講演ノート。
    case sonnet
  }

  public let model: Model
  public let instructions: String
  /// 講演の文章など、命令として扱わせない入力。
  public let input: String
  /// 決まった形で受け取るときのJSON Schema。
  public let schema: String?
  public let timeout: TimeInterval
  /// 返事ができるたびに、初めからそこまでの文章を渡す。呼び直したときは、初めからになる。
  public let onText: (@Sendable (String) -> Void)?

  public init(
    model: Model, instructions: String, input: String, schema: String? = nil,
    timeout: TimeInterval, onText: (@Sendable (String) -> Void)? = nil
  ) {
    self.model = model
    self.instructions = instructions
    self.input = input
    self.schema = schema
    self.timeout = timeout
    self.onText = onText
  }
}

public enum LanguageModelError: Error, Equatable {
  case usageLimit
  case offline
  case notLoggedIn
  case timedOut
  /// 理由には、送った文章も返ってきた文章も含めない。
  case failed(String)

  /// 内容のせいではなく、時間をおけば直る状態。失敗の回数に数えない。
  public var isTemporary: Bool {
    switch self {
    case .usageLimit, .offline, .notLoggedIn: true
    case .timedOut, .failed: false
    }
  }
}

public protocol LanguageModel: Sendable {
  /// 返事の文章を返す。`schema` を指定したときは、その形のJSON。
  func respond(to request: LanguageModelRequest) async throws -> String
}
