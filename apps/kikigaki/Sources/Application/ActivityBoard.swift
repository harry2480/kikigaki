import Domain
import Foundation

/// 画面に送る変化を、番号を付けて覚えておく。
///
/// 画面は最後に受け取った番号を渡し、その続きを受け取る。記録の中身はDBから読む。
final class ActivityBoard: @unchecked Sendable {
  enum Change: Hashable, Sendable {
    case segment(Segment.ID)
    case talk(Talk.ID)
    case digests
    case questions(Talk.ID)
  }

  private static let capacity = 5_000

  // 下の変数には必ずlockを通して触れる
  private let lock = NSLock()
  private let boot = UUID().uuidString.prefix(8)
  private var changes: [Change] = []
  private var firstNumber = 0
  private var talkID: Talk.ID?
  private var latestDraft: TranscriptDraft?
  private var latestAnswer: AnswerDraft?
  private var preparationProgress: PreparationProgress?
  private var backgroundImports: [BackgroundImport] = []
  private var databaseFailing = false
  private var transcriptionUnavailable = false

  func add(_ change: Change) {
    lock.withLock {
      changes.append(change)
      if changes.count > Self.capacity {
        // 1件ずつ詰めると遅いので、まとめて捨てる
        changes.removeFirst(Self.capacity / 5)
        firstNumber += Self.capacity / 5
      }
    }
  }

  var cursor: String { lock.withLock { cursor(firstNumber + changes.count) } }

  /// `cursor` より後の変化。アプリが再起動したか、古すぎて続きが分からなければnil。
  func changes(after cursor: String) -> (changes: [Change], cursor: String)? {
    lock.withLock {
      let parts = cursor.split(separator: "-")
      guard parts.count == 2, parts[0] == boot, let number = Int(parts[1]),
        (firstNumber...firstNumber + changes.count).contains(number)
      else { return nil }
      return (
        Array(changes[(number - firstNumber)...]), self.cursor(firstNumber + changes.count)
      )
    }
  }

  private func cursor(_ number: Int) -> String { "\(boot)-\(number)" }

  /// 録音中の講演。
  var currentTalkID: Talk.ID? {
    get { lock.withLock { talkID } }
    set { lock.withLock { talkID = newValue } }
  }

  /// 一番新しい、書きかけの文。
  var draft: TranscriptDraft? {
    get { lock.withLock { latestDraft } }
    set { lock.withLock { latestDraft = newValue } }
  }

  /// 作っている途中の答え。
  var answer: AnswerDraft? {
    get { lock.withLock { latestAnswer } }
    set { lock.withLock { latestAnswer = newValue } }
  }

  /// 音声の準備の進み具合。
  var preparation: PreparationProgress? {
    get { lock.withLock { preparationProgress } }
    set { lock.withLock { preparationProgress = newValue } }
  }

  /// 裏で進めている取り込みと、その結果。始めた順。
  var imports: [BackgroundImport] { lock.withLock { backgroundImports } }

  /// 前にできた講演の知らせと、入れ直したものの前の失敗は片付ける。ほかの失敗は、閉じるまで残す。
  func addImport(_ item: BackgroundImport) {
    lock.withLock {
      backgroundImports.removeAll {
        if case .done = $0.state { true } else { $0.source == item.source }
      }
      backgroundImports.append(item)
    }
  }

  func setImport(_ id: BackgroundImport.ID, _ state: BackgroundImport.State) {
    lock.withLock {
      // できた講演は一覧に出るので、知らせは一番新しいものだけを残す
      if case .done = state {
        backgroundImports.removeAll { if case .done = $0.state { true } else { false } }
      }
      guard let index = backgroundImports.firstIndex(where: { $0.id == id }) else { return }
      backgroundImports[index].state = state
    }
  }

  func removeImport(_ id: BackgroundImport.ID) {
    lock.withLock { backgroundImports.removeAll { $0.id == id } }
  }

  var isDatabaseFailing: Bool {
    get { lock.withLock { databaseFailing } }
    set { lock.withLock { databaseFailing = newValue } }
  }

  var isTranscriptionUnavailable: Bool {
    get { lock.withLock { transcriptionUnavailable } }
    set { lock.withLock { transcriptionUnavailable = newValue } }
  }
}
