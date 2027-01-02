import Domain
import Foundation

/// 値を1つ守る箱。
public final class Locked<Value: Sendable>: @unchecked Sendable {
  // valueには必ずlockを通して触れる
  private let lock = NSLock()
  private var value: Value

  public init(_ value: Value) { self.value = value }

  public func withLock<Result>(_ body: (inout Value) throws -> Result) rethrows -> Result {
    lock.lock()
    defer { lock.unlock() }
    return try body(&value)
  }

  public var current: Value { withLock { $0 } }
}

public final class FakeCapture: AudioCapture {
  public static let builtIn = AudioSource(
    id: "builtin", name: "内蔵マイク", kind: .builtInMicrophone)
  public static let external = AudioSource(id: "usb", name: "外付けマイク", kind: .microphone)
  public static let app = AudioSource(id: "app:meeting", name: "会議アプリ", kind: .app)
  public static let system = AudioSource(id: "system", name: "Macの音すべて", kind: .system)

  private let continuation = Locked<AsyncStream<CaptureEvent>.Continuation?>(nil)
  public let startCount = Locked(0)
  public let source = Locked<AudioSource?>(nil)
  public let stopCount = Locked(0)
  public let error = Locked<CaptureError?>(nil)

  public init() {}

  public func sources() -> [AudioSource] { [Self.builtIn, Self.external, Self.app, Self.system] }

  public func start(source: AudioSource) async throws -> AsyncStream<CaptureEvent> {
    if let error = error.current { throw error }
    let (stream, continuation) = AsyncStream<CaptureEvent>.makeStream()
    self.continuation.withLock { $0 = continuation }
    startCount.withLock { $0 += 1 }
    self.source.withLock { $0 = source }
    return stream
  }

  public func stop() async {
    stopCount.withLock { $0 += 1 }
    continuation.withLock {
      $0?.finish()
      $0 = nil
    }
  }

  public func send(_ event: CaptureEvent) {
    _ = continuation.withLock { $0?.yield(event) }
  }
}

/// 決めた動画を返す。
public final class FakeVideoSite: VideoSite {
  public let video = Locked(
    Video(
      title: "公開の講演", state: .finished, startedAt: Date(timeIntervalSince1970: 1_700_000_000),
      seconds: 10))
  public let findError = Locked<VideoSiteError?>(nil)
  /// 受け取れたファイル。nilなら失敗する。
  public let file = Locked<URL?>(nil)
  /// 動画の番号ごとに、受け取れるファイル。無ければ `file` を使う。
  public let files = Locked<[String: URL]>([:])
  /// 受け取っている途中で待たせる。
  public let isHeld = Locked(false)
  public let links = Locked<[VideoLink]>([])
  /// 片付けるたびに、残した動画。
  public let discarded = Locked<[[VideoLink]]>([])

  public init() {}

  public func find(_ link: VideoLink) async throws -> Video {
    links.withLock { $0.append(link) }
    if let error = findError.current { throw error }
    return video.current
  }

  public func download(
    _ link: VideoLink, onProgress: @escaping @Sendable (Double?) -> Void
  ) async throws -> URL {
    onProgress(0.4)
    while isHeld.current { try await Task.sleep(for: .milliseconds(10)) }
    guard let file = files.current[link.id] ?? file.current else {
      throw VideoSiteError.unavailable
    }
    return file
  }

  public let isPlayableFromStart = Locked(true)

  public func canPlayFromStart(_ link: VideoLink) async throws -> Bool {
    isPlayableFromStart.current
  }

  public let versions = Locked(["2026.01.01"])
  public let updateError = Locked<VideoSiteError?>(nil)

  public func version() async throws -> String {
    guard let version = versions.current.last else { throw VideoSiteError.notInstalled("yt-dlp") }
    return version
  }

  public func update() async throws {
    while isHeld.current { try await Task.sleep(for: .milliseconds(10)) }
    if let error = updateError.current { throw error }
    versions.withLock { $0.append("2026.02.02") }
  }

  public func discardDownloads(except links: [VideoLink]) {
    discarded.withLock { $0.append(links) }
  }
}

public final class FakeSleepPreventer: SleepPreventer {
  public let isActive = Locked(false)

  public init() {}

  public func begin() { isActive.withLock { $0 = true } }
  public func end() { isActive.withLock { $0 = false } }
}

/// 音を作る。
public enum Sound {
  /// 声の代わりに使う、はっきり聞こえる音。
  public static func voice(_ seconds: Double) -> [Int16] {
    (0..<Int(seconds * 16_000)).map { Int16(8_000 * sin(Double($0) * 0.1)) }
  }

  public static func silence(_ seconds: Double) -> [Int16] {
    Array(repeating: 0, count: Int(seconds * 16_000))
  }
}

/// 条件が成り立つまで待つ。成り立たなければfalse。
///
/// 裏の処理は優先度が低く、混んだCIでは何秒も進まないことがある。成り立てばすぐ戻るので、長めに待つ。
public func eventually(
  _ condition: @Sendable () async throws -> Bool
) async rethrows -> Bool {
  let deadline = ContinuousClock.now + .seconds(60)
  while true {
    if try await condition() { return true }
    if ContinuousClock.now >= deadline { return false }
    try? await Task.sleep(for: .milliseconds(10))
  }
}

public final class FakeTranscriber: Transcriber {
  public let error = Locked<TranscriberError?>(nil)
  public let count = Locked(0)
  /// trueの間は、文字起こしが終わらない。
  public let isBlocked = Locked(false)
  public let unloadCount = Locked(0)
  public let prepareCount = Locked(0)
  /// 書きかけの文として渡された音声の長さ(標本の数)。
  public let draftLengths = Locked<[Int]>([])
  private let sentences: [String]

  public init(sentences: [String] = ["Hello, this is a talk."]) { self.sentences = sentences }

  public func transcribe(_ samples: [Int16], language: SpeechLanguage) async throws -> String {
    if let error = error.current { throw error }
    let index = count.withLock { value in
      defer { value += 1 }
      return value
    }
    while isBlocked.current { await Task.yield() }
    return sentences[index % sentences.count]
  }

  public func prepare() async throws { prepareCount.withLock { $0 += 1 } }

  /// 渡された音声が長いほど、長い文を返す。
  public func draft(_ samples: [Int16], language: SpeechLanguage) async throws -> String {
    if let error = error.current { throw error }
    draftLengths.withLock { $0.append(samples.count) }
    let words = sentences[count.current % sentences.count].split(separator: " ")
    return words.prefix(max(1, samples.count / 5_000)).joined(separator: " ")
  }

  public func unload() async { unloadCount.withLock { $0 += 1 } }
}

/// 10秒ごとに2人が代わる代わる話しているとみなす。
public final class FakeDiarizer: SpeakerDiarizer {
  public let error = Locked<SpeakerDiarizerError?>(nil)
  public let count = Locked(0)
  /// trueの間は、判定が終わらない。
  public let isBlocked = Locked(false)

  public init() {}

  public func turns(
    in range: AudioRange, read: @escaping @Sendable (AudioRange) throws -> [Int16]
  ) async throws -> [SpeakerTurn] {
    count.withLock { $0 += 1 }
    while isBlocked.current { try await Task.sleep(for: .milliseconds(1)) }
    if let error = error.current { throw error }
    return stride(from: 0.0, to: range.seconds, by: 10).enumerated().compactMap { index, offset in
      AudioRange(
        start: .init(seconds: range.start.seconds + offset),
        end: min(range.end, .init(seconds: range.start.seconds + offset + 10))
      ).map { SpeakerTurn(voice: index.isMultiple(of: 2) ? "A" : "B", range: $0) }
    }
  }
}

extension SpeakerRepository {
  /// 一番古い講演の話者を、判定できなかったことにする。ノートだけを試すときに使う。
  public func skipNext() async throws {
    guard let talk = try await claimNext() else { return }
    try await setStatus(.failed, talkID: talk.id)
  }
}

/// 頼まれた形で返事をするClaudeの代わり。
public final class FakeLanguageModel: LanguageModel {
  public let error = Locked<LanguageModelError?>(nil)
  public let requests = Locked<[LanguageModelRequest]>([])
  /// 訳を返さない区間。
  public let omitted = Locked<Set<Int64>>([])
  /// 途中まで答えた所で待たせる。
  public let isHeld = Locked(false)
  /// 聞き取りが怪しい所として挙げる語句と候補。
  public let doubts = Locked<[String: [String]]>([:])
  /// `doubts` のうち、確実だと答える語句。
  public let sureDoubts = Locked<Set<String>>([])
  /// 講演の区切りを頼まれたとき、いくつの文ごとに1つの講演とするか。0なら、全体で1つの講演とする。
  public let talkLength = Locked(0)

  public init() {}

  public func respond(to request: LanguageModelRequest) async throws -> String {
    requests.withLock { $0.append(request) }
    if let error = error.current { throw error }
    if request.schema?.contains(#""talks""#) == true {
      while isHeld.current { try await Task.sleep(for: .milliseconds(10)) }
      let ids = request.input.matches(of: /<segment id="(\d+)"/).compactMap { Int64($0.1) }
      let length = talkLength.current > 0 ? talkLength.current : max(ids.count, 1)
      let items = stride(from: 0, to: ids.count, by: length).enumerated().map { number, start in
        #"{"first":\#(ids[start]),"last":\#(ids[min(start + length, ids.count) - 1]),"title":"\#(number + 1)つ目の講演","speaker":"講演者","repeated":false,"sure":\#(number != 1)}"#
      }
      return #"{"talks":[\#(items.joined(separator: ","))]}"#
    }
    if request.schema?.contains(#""doubts""#) == true {
      let segments = request.input.matches(of: /<segment id="(\d+)">(.*)<\/segment>/)
      let items = doubts.current.sorted { $0.key < $1.key }.map { phrase, candidates in
        let ids = segments.filter { $0.2.contains(phrase) }.compactMap { Int64($0.1) }
        return
          #"{"phrase":"\#(phrase)","candidates":\#(candidates),"reason":"\#(phrase)の理由","ids":\#(ids),"sure":\#(sureDoubts.current.contains(phrase))}"#
      }
      return #"{"doubts":[\#(items.joined(separator: ","))]}"#
    }
    if request.schema != nil {
      let items = request.input.matches(of: /<segment id="(\d+)">/)
        .compactMap { Int64($0.1) }
        .filter { !omitted.current.contains($0) }
        .map { #"{"id":\#($0),"text":"\#($0)番の訳です。"}"# }
      return #"{"translations":[\#(items.joined(separator: ","))]}"#
    }
    let sections = request.instructions.matches(of: /@@@(.+?)@@@/).map { String($0.1) }
    if let onText = request.onText {
      onText("答えの途中")
      while isHeld.current { try await Task.sleep(for: .milliseconds(10)) }
      return "答えの途中と、終わり\n\n@@@続きの質問@@@\n- 次の質問?"
    }
    while isHeld.current { try await Task.sleep(for: .milliseconds(10)) }
    guard !sections.isEmpty else { return "## 全体のまとめ\n\n- まとめの本文" }
    return sections.map { "@@@\($0)@@@\n- \($0)の中身" }.joined(separator: "\n")
  }
}

public final class FakeNetwork: NetworkStatus {
  public let online = Locked(true)
  public init() {}
  public func isOnline() -> Bool { online.current }
}

public final class FakeDevice: DeviceStatus {
  public let bytes = Locked<Int64>(100_000_000_000)
  public let powerStatus = Locked(PowerStatus(isPluggedIn: true, percent: 80))
  public init() {}
  public func freeBytes() throws -> Int64 { bytes.current }
  public func power() -> PowerStatus { powerStatus.current }
}

public final class FakeExternalServices: ExternalServices {
  public let user = Locked<String?>("owner@example.com")
  public init() {}
  public func checkTailscale() async -> CheckResult {
    .init(isOK: false, message: "Tailscaleにつながっていません。スマホからは使えません")
  }
  public func checkClaude() async -> CheckResult { .init(isOK: true, message: "ログイン済み") }
  public func tailscaleUser() async -> String? { user.current }
}

public final class FakeOwnerStore: OwnerStore {
  private let login: Locked<String?>
  public init(_ login: String? = nil) { self.login = Locked(login) }
  public func load() -> String? { login.current }
  public func save(_ login: String) throws { self.login.withLock { $0 = login } }
}

public final class FakeLog: ActivityLog {
  public let messages = Locked<[String]>([])
  public init() {}
  public func record(_ message: String) { messages.withLock { $0.append(message) } }
}

extension DoubtRepository {
  /// 一番古い講演の怪しい所を、探せなかったことにする。ノートだけを試すときに使う。
  public func skipNext() async throws {
    guard let talk = try await claimNext(excluding: []) else { return }
    try await setStatus(.failed, talkID: talk.id)
  }

  /// 自動では直さずに、見つけた所を保存する。
  public func complete(talkID: Talk.ID, doubts: [Doubt.Content]) async throws -> Set<Segment.ID> {
    try await complete(talkID: talkID, doubts: doubts, sure: [], isTranslationNeeded: { _ in true })
  }
}
