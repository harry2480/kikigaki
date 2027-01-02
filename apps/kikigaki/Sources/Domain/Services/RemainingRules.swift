import Foundation

/// ある講演の処理が終わるまでの、およその秒数。前に並んでいる処理が終わるのを待つ時間も含む。
public struct RemainingWork: Equatable, Sendable {
  public let talkID: Talk.ID
  public let kind: WorkProgress.Kind
  public let seconds: Double

  public init(talkID: Talk.ID, kind: WorkProgress.Kind, seconds: Double) {
    self.talkID = talkID
    self.kind = kind
    self.seconds = seconds
  }
}

/// 実際にかかった時間から分かった、処理の速さ。
public struct WorkPace: Equatable, Sendable {
  /// 1件にかかる秒数。まだ測れていない処理は無い。
  public var secondsPerItem: [WorkProgress.Kind: Double] = [:]
  /// 講演ごとの処理の、見込みに対する倍率。
  public var factors: [WorkProgress.Kind: Double] = [:]

  public init() {}

  /// 1つの講演の処理が終わった。見込みとの違いを、次からの見込みに半分だけ入れる。
  public mutating func learn(_ kind: WorkProgress.Kind, expected: Double, actual: Double) {
    guard expected > 0 else { return }
    let ratio = min(5, max(0.2, actual / expected))
    factors[kind] = ((factors[kind] ?? 1) + ratio) / 2
  }
}

/// いま動いている、講演ごとの処理。
public struct RunningJob: Equatable, Sendable {
  public let talkID: Talk.ID
  public let kind: WorkProgress.Kind
  public let done: Int
  public let total: Int
  /// 最後に1件進んでからの秒数。
  public let secondsSinceStep: Double

  public init(
    talkID: Talk.ID, kind: WorkProgress.Kind, done: Int, total: Int, secondsSinceStep: Double
  ) {
    self.talkID = talkID
    self.kind = kind
    self.done = done
    self.total = total
    self.secondsSinceStep = secondsSinceStep
  }
}

/// 処理が終わるまでの時間の見積もり。
///
/// 処理の種類ごとに列が1つあり、古い講演から1つずつ進む。その順番どおりに終わる時刻を並べる。
public enum RemainingRules {
  /// 講演ごとの処理にかかる見込みの秒数。数分から8時間の講演で実測した時間に合わせた。
  public static func expected(_ kind: WorkProgress.Kind, minutes: Double) -> Double {
    switch kind {
    case .transcription, .translation: 0
    case .speakers: 1 + 0.25 * minutes
    case .division: 10 + 0.03 * minutes
    case .doubts: 5 + 3.5 * pow(minutes, 0.7)
    case .note: 40 + 12 * pow(minutes, 0.67)
    }
  }

  public static func minutes(_ talk: Talk) -> Double {
    talk.end.map { max(0, $0.seconds - talk.start.seconds) / 60 } ?? 0
  }

  /// 終わっていない処理の残り時間。速さがまだ分からない処理と、それを待つ処理は含まない。
  /// - Parameters:
  ///   - talks: 終わった講演のうち、講演ごとの処理が残っているもの。
  ///   - works: 件数を数える処理の進み具合。録音中の講演も含む。
  public static func estimate(
    talks: [Talk], works: [WorkProgress], running: [RunningJob], pace: WorkPace
  ) -> [RemainingWork] {
    let talks = talks.sorted { $0.id < $1.id }
    var result: [RemainingWork] = []
    // 分からない時間は無限大にして、それを待つ処理にも伝える

    func items(
      _ kind: WorkProgress.Kind, after ready: [Talk.ID: Double] = [:]
    ) -> [Talk.ID: Double] {
      var ends: [Talk.ID: Double] = [:]
      var time = 0.0
      for work in works.filter({ $0.kind == kind }).sorted(by: { $0.talkID < $1.talkID }) {
        let seconds = pace.secondsPerItem[kind].map { $0 * Double(work.unfinished) } ?? .infinity
        time = max(time, ready[work.talkID] ?? 0) + seconds
        ends[work.talkID] = time
      }
      result += ends.map { .init(talkID: $0.key, kind: kind, seconds: $0.value) }
      return ends
    }

    func jobs(
      _ kind: WorkProgress.Kind, _ waiting: [Talk], after ready: [Talk.ID: Double]
    ) -> [Talk.ID: Double] {
      func length(_ talk: Talk) -> Double {
        expected(kind, minutes: minutes(talk)) * (pace.factors[kind] ?? 1)
      }
      var waiting = waiting
      var ends: [Talk.ID: Double] = [:]
      var time = 0.0
      if let job = running.first(where: { $0.kind == kind }),
        let index = waiting.firstIndex(where: { $0.id == job.talkID })
      {
        let talk = waiting.remove(at: index)
        let left = length(talk) * Double(job.total - job.done) / Double(max(1, job.total))
        // 見込みより長くかかっても、終わる直前だとは言わない
        time = max(left - job.secondsSinceStep, left / 2)
        ends[talk.id] = time
      }
      while let earliest = waiting.map({ ready[$0.id] ?? 0 }).min() {
        let start = max(time, earliest)
        guard let index = waiting.firstIndex(where: { (ready[$0.id] ?? 0) <= start }) else { break }
        let talk = waiting.remove(at: index)
        time = start + length(talk)
        ends[talk.id] = time
      }
      result += ends.map { .init(talkID: $0.key, kind: kind, seconds: $0.value) }
      return ends
    }

    func isLeft(_ status: ProcessingStatus?) -> Bool {
      status == .pending || status == .processing
    }

    let transcribed = items(.transcription)
    _ = items(.translation, after: transcribed)
    let spoken = jobs(.speakers, talks.filter { isLeft($0.speakerStatus) }, after: transcribed)
    let ready = transcribed.merging(spoken, uniquingKeysWith: max)
    _ = jobs(
      .division,
      talks.filter { $0.divisionStatus == .pending || $0.divisionStatus == .processing },
      after: ready)
    // 分け方が決まるまで、順番が来ない
    let decided = talks.filter { $0.divisionStatus == nil }
    let fixed = jobs(.doubts, decided.filter { isLeft($0.doubtStatus) }, after: transcribed)
    // 聞き間違いを直してから、ノートを作る
    _ = jobs(
      .note, decided.filter { isLeft($0.noteStatus) },
      after: ready.merging(fixed, uniquingKeysWith: max))
    return result.filter { $0.seconds.isFinite }
      .sorted { ($0.talkID, $0.kind.rawValue) < ($1.talkID, $1.kind.rawValue) }
  }
}
