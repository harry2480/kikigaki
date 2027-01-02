import Domain
import Foundation

/// 裏の処理にかかった時間を測り、残り時間の見積もりに使う。アプリを終えると忘れる。
public final class WorkClock: @unchecked Sendable {
  private struct Job {
    let talk: Talk
    let startedAt: Date
    var steppedAt: Date
    var done = 0
    var total = 1
    /// 前に作り終えた部分から始めた。かかった時間が短いので、速さの目安にしない。
    var isResumed = false
  }

  /// 速さを測るのに使う、新しいほうからの回数。
  private static let sampleCount = 30
  /// これより間が空いたら、測り直す(秒)。
  private static let longestGap = 120.0

  // 下の変数には必ずlockを通して触れる
  private let lock = NSLock()
  private var jobs: [WorkProgress.Kind: Job] = [:]
  private var samples: [WorkProgress.Kind: [(at: Date, count: Int)]] = [:]
  private var pace = WorkPace()

  public init() {}

  func start(_ kind: WorkProgress.Kind, _ talk: Talk, at date: Date) {
    lock.withLock { jobs[kind] = Job(talk: talk, startedAt: date, steppedAt: date) }
  }

  func step(_ progress: WorkProgress, at date: Date) {
    lock.withLock {
      guard var job = jobs[progress.kind], job.talk.id == progress.talkID else { return }
      if job.done != progress.done { job.steppedAt = date }
      job.done = progress.done
      job.total = progress.total
      jobs[progress.kind] = job
    }
  }

  func resume(_ kind: WorkProgress.Kind) { lock.withLock { jobs[kind]?.isResumed = true } }

  /// `isDone` は、初めから終わりまで作れたか。
  func stop(_ kind: WorkProgress.Kind, isDone: Bool, at date: Date) {
    lock.withLock {
      guard let job = jobs.removeValue(forKey: kind) else { return }
      let seconds = date.timeIntervalSince(job.startedAt)
      // 声の無い講演はすぐに終わるので、目安にしない
      guard isDone, !job.isResumed, seconds >= 1 else { return }
      pace.learn(
        kind, expected: RemainingRules.expected(kind, minutes: RemainingRules.minutes(job.talk)),
        actual: seconds)
    }
  }

  /// 件数を数える処理が、`count` 件進んだ。
  func count(_ kind: WorkProgress.Kind, _ count: Int, at date: Date) {
    lock.withLock {
      var list = samples[kind] ?? []
      if let last = list.last, date.timeIntervalSince(last.at) > Self.longestGap { list = [] }
      list = (list + [(date, count)]).suffix(Self.sampleCount)
      samples[kind] = list
      guard list.count >= 3, let first = list.first else { return }
      // 初めの1回は、始まった時刻が分からないので数えない
      let items = list.dropFirst().reduce(0) { $0 + $1.count }
      pace.secondsPerItem[kind] = date.timeIntervalSince(first.at) / Double(max(1, items))
    }
  }

  func snapshot(at date: Date) -> (running: [RunningJob], pace: WorkPace) {
    lock.withLock {
      (
        jobs.map { kind, job in
          .init(
            talkID: job.talk.id, kind: kind, done: job.done, total: job.total,
            secondsSinceStep: max(0, date.timeIntervalSince(job.steppedAt)))
        }, pace
      )
    }
  }
}
