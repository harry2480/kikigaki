import Foundation

/// 録る音の出どころ。
public struct AudioSource: Identifiable, Hashable, Sendable, Codable {
  public enum Kind: String, Sendable, Codable {
    case builtInMicrophone, microphone
    /// 1つのアプリが鳴らす音。
    case app
    /// Macの中で鳴るすべての音。
    case system
    /// YouTubeのライブ配信。`id` は動画の番号。録る音の一覧には出ない。
    case broadcast
    /// 上と同じ配信を、最初から受け取る。追いつくまでは、実際より速く届く。
    case broadcastFromStart

    public var isBroadcast: Bool { self == .broadcast || self == .broadcastFromStart }
  }

  public let id: String
  public let name: String
  public let kind: Kind

  public init(id: String, name: String, kind: Kind) {
    self.id = id
    self.name = name
    self.kind = kind
  }

  public var isMicrophone: Bool { kind == .builtInMicrophone || kind == .microphone }
}

public enum CaptureEvent: Sendable {
  /// 16kHz、モノラルの音。
  case samples([Int16])
  /// 使っていたマイクが外れ、別のマイクに切り替わった。マイクのほかでは起きない。
  case switched(to: AudioSource)
  /// 使えるマイクが無いか、選んだアプリが動いていない。見つかり次第、録音に戻る。
  case unavailable
  /// 配信が終わった。録音を止める。ほかの録音元では起きない。
  case ended
}

public enum CaptureError: Error, Equatable {
  case permissionDenied
  case sourceNotFound
  case failed(String)
}

/// マイクか、Macの中の音の取り込み。
public protocol AudioCapture: Sendable {
  func sources() -> [AudioSource]
  /// 取り込みを始める。`stop()` で流れが終わる。
  func start(source: AudioSource) async throws -> AsyncStream<CaptureEvent>
  func stop() async
}

/// 録音中の1つの音声ファイル。
public protocol AudioFileWriter: Sendable {
  var name: String { get }
  /// 音を追記し、終わりの位置を返す。書き込めないときは音を持ち続け、次に書き直す。
  func append(_ samples: [Int16]) async -> AudioPosition
  /// 書き込めずに持ち続けている音があるか。
  var isFailing: Bool { get async }
  /// 残りを書き出し、長さの欄を直して閉じる。
  func close() async throws
}

public struct StoredAudioFile: Equatable, Sendable {
  public let name: String
  public let length: AudioPosition
  /// 最後に音が書かれた時刻。
  public let modifiedAt: Date

  public init(name: String, length: AudioPosition, modifiedAt: Date) {
    self.name = name
    self.length = length
    self.modifiedAt = modifiedAt
  }
}

public enum AudioStoreError: Error, Equatable {
  /// 指定した区間が、まだファイルに書かれていない。
  case incomplete
}

/// 音声ファイルの置き場所。
public protocol AudioFileStore: Sendable {
  func create(at date: Date) throws -> any AudioFileWriter
  func read(_ name: String, range: AudioRange) throws -> [Int16]
  /// 音の長さ。ファイルは変えない。
  func length(of name: String) throws -> AudioPosition
  /// 途中で落ちた録音の長さの欄を直し、すべてのファイルを返す。音のデータは変えない。
  func repairAll() throws -> [StoredAudioFile]
}

public enum AudioImportError: Error, Equatable {
  /// 音声として読めない。
  case unreadable
  /// macOSでは読めず、ほかの形式を読むffmpegも入っていない。
  case needsConverter
  /// 1つのWAVファイルに収まらない。
  case tooLong
  /// つなぐファイルのうち、上から何番目かで起きた失敗。1から数える。
  indirect case inFile(Int, AudioImportError)
}

/// ほかの機器で録った音声の取り込み。
public protocol AudioImporter: Sendable {
  /// 受け取ったファイルを一時的に置く場所。`fileName` は形式を知るためだけに使う。
  func makeUpload(fileName: String) throws -> URL
  /// `makeUpload` で作ったファイル。`name` はその場所の最後の部分。
  func upload(named name: String) -> URL
  func discard(_ upload: URL)
  /// 前の起動で残ったもののうち、`names` のほかを消す。
  func discardUploads(except names: Set<String>)
  /// 録音と同じ形に変え、順につないで1つの音声ファイルとして置き場所に加える。
  /// 途中で失敗したら何も加えない。
  ///
  /// - Parameters:
  ///   - firstEndedAt: 初めのファイルの音の、最後の時刻。
  ///   - now: 音声の終わりは、これより後にしない。
  ///   - onProgress: 変え終えた割合(0から1)。長さが分からない間はnil。
  func adopt(
    _ uploads: [URL], firstEndedAt: Date, now: Date, onProgress: (Double?) -> Void
  ) throws -> StoredAudioFile
}

/// 声があるかを調べる。1つの録音の間、順番に音を渡す。
public protocol SpeechDetector: Sendable {
  /// `speechFrameLength` 個ずつ渡す。
  func hasSpeech(_ samples: [Int16]) async throws -> Bool
}

/// 声を調べる単位。Silero VADに合わせて32ミリ秒。
public let speechFrameLength = 512

/// 録音中にMacを眠らせない。
public protocol SleepPreventer: Sendable {
  func begin()
  func end()
}
