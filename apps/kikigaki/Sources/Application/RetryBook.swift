import Domain
import Foundation

/// 失敗した処理の回数と、次にやり直す時刻。
struct RetryBook<ID: Hashable & Sendable> {
  private var failures: [ID: Int] = [:]
  private var waiting: [ID: Date] = [:]

  /// まだやり直す時刻になっていないもの。
  func resting(at date: Date) -> Set<ID> {
    Set(waiting.filter { $0.value > date }.keys)
  }

  /// 失敗を数える。自動でやり直すならtrue、手動に回すならfalse。
  mutating func fail(_ id: ID, at date: Date) -> Bool {
    let count = failures[id, default: 0] + 1
    let delay = RetryPolicy.delay(afterFailures: count)
    waiting[id] = delay.map { date.addingTimeInterval($0) }
    failures[id] = delay == nil ? nil : count
    return delay != nil
  }

  mutating func clear(_ id: ID) {
    failures[id] = nil
    waiting[id] = nil
  }
}
