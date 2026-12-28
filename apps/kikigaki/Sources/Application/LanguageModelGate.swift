import Domain
import Foundation

/// 翻訳とノートで共通の、Claudeを呼ぶ前の門番。
///
/// 利用上限、通信切れ、ログイン切れの間は呼ばず、決めた時間がたつか、直ったら再び試す。
public actor LanguageModelGate: LanguageModel {
  private static let offlineDelay: TimeInterval = 30

  private let base: any LanguageModel
  private let network: any NetworkStatus
  private let now: @Sendable () -> Date
  private var problem: LanguageModelError?
  private var retryAt = Date.distantPast

  public init(
    base: any LanguageModel, network: any NetworkStatus,
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.base = base
    self.network = network
    self.now = now
  }

  /// 今の問題。画面の警告に使う。
  public var currentProblem: LanguageModelError? {
    if !network.isOnline() { return .offline }
    return problem == .offline ? nil : problem
  }

  /// 今呼べば試せるか。
  public var isOpen: Bool {
    guard network.isOnline() else { return false }
    return problem == nil || problem == .offline && wasOffline || now() >= retryAt
  }

  /// 通信が切れていたと分かっているか。戻ったらすぐに試す。
  private var wasOffline = false

  /// 手動のやり直し。待たずに次の呼び出しを試す。
  public func reset() {
    retryAt = .distantPast
  }

  public func respond(to request: LanguageModelRequest) async throws -> String {
    guard network.isOnline() else {
      wasOffline = true
      throw close(.offline)
    }
    if !isOpen, let problem { throw problem }
    wasOffline = false
    do {
      let response = try await base.respond(to: request)
      problem = nil
      return response
    } catch let error as LanguageModelError {
      // 通信が切れたための時間切れや失敗を、内容の失敗と数えない
      if !network.isOnline() {
        wasOffline = true
        throw close(.offline)
      }
      throw error.isTemporary ? close(error) : error
    }
  }

  private func close(_ error: LanguageModelError) -> LanguageModelError {
    problem = error
    let delay = error == .offline ? Self.offlineDelay : RetryPolicy.usageLimitDelay
    retryAt = now().addingTimeInterval(delay)
    return error
  }
}
