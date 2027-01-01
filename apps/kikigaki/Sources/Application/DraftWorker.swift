import Domain
import Foundation

/// 話している途中の、書きかけの文。区切れると、正式な文字起こしに置き換わる。DBには残さない。
public struct TranscriptDraft: Equatable, Sendable {
  public let talkID: Talk.ID
  public let start: AudioPosition
  public let startedAt: Date
  public let text: String
}

/// まだ区切れていない音声を繰り返し文字にし、話している途中から読めるようにする。
///
/// 文字起こしの部品は途中経過を出せないので、話し始めからの音声を毎回まるごと文字にし直す。
/// 正式な文字起こしが優先で、こちらは失敗しても何も残さない。
actor DraftWorker {
  /// 次に試すまでの秒数の下限と上限。
  static let intervals = 0.3...3.0
  /// 部品を休ませる長さ。かかった時間の何倍か。長い文ほど間を空け、電池の減りを抑える。
  static let restRatio = 1.0
  private static let failureRest = 30.0

  private let pipeline: SegmentPipeline
  private let transcription: TranscriptionWorker
  private let transcriber: any Transcriber
  private let talks: any TalkRepository
  private let currentTalkID: @Sendable () -> Talk.ID?
  private let onDraft: @Sendable (TranscriptDraft) -> Void

  private var isSuspended = false
  /// モデルを読み込んだ講演。
  private var preparedTalkID: Talk.ID?
  /// 前に文字にした音声。同じ音声は繰り返さない。
  private var lastRange: AudioRange?

  init(
    pipeline: SegmentPipeline, transcription: TranscriptionWorker, transcriber: any Transcriber,
    talks: any TalkRepository, currentTalkID: @escaping @Sendable () -> Talk.ID?,
    onDraft: @escaping @Sendable (TranscriptDraft) -> Void
  ) {
    self.pipeline = pipeline
    self.transcription = transcription
    self.transcriber = transcriber
    self.talks = talks
    self.currentTalkID = currentTalkID
    self.onDraft = onDraft
  }

  func setSuspended(_ suspended: Bool) { isSuspended = suspended }

  /// 取り消されるまで続ける。
  func run() async {
    var rest = Self.intervals.lowerBound
    while (try? await Task.sleep(for: .seconds(rest))) != nil {
      let startedAt = ContinuousClock.now
      do {
        try await update()
        rest = Self.rest(after: (ContinuousClock.now - startedAt) / .seconds(1))
      } catch {
        // 知らせるのは正式な文字起こしに任せる
        rest = Self.failureRest
      }
    }
  }

  static func rest(after seconds: Double) -> Double {
    min(max(seconds * restRatio, intervals.lowerBound), intervals.upperBound)
  }

  func update() async throws {
    // 最初の文を待たせないよう、話し始める前にモデルを読み込む
    if !isSuspended, let talkID = currentTalkID(), talkID != preparedTalkID {
      preparedTalkID = talkID
      try await transcriber.prepare()
    }
    guard !isSuspended, await !transcription.isProcessing,
      let speech = await pipeline.openSpeech(), speech.range != lastRange,
      let talkID = currentTalkID(), let talk = try await talks.find(talkID)
    else { return }
    let text = try await transcriber.draft(speech.samples, language: talk.language)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    lastRange = speech.range
    // 文字にしている間に講演が変わったら、どちらの文か分からないので捨てる
    guard !text.isEmpty, talkID == currentTalkID() else { return }
    onDraft(
      .init(
        talkID: talkID, start: speech.range.start, startedAt: speech.startedAt,
        text: ProductNames.spell(text)))
  }
}
