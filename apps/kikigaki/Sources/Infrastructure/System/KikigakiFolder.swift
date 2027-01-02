import Domain
import Foundation

#if os(Windows)
  import CWindows
#endif

/// 保存先のフォルダ。初期値は `~/Kikigaki`。
public struct KikigakiFolder: Sendable {
  public let root: URL

  public init(root: URL? = nil) throws {
    self.root = root ?? ExecutableFinder.home.appendingPathComponent("Kikigaki")
    for folder in [audio, notes, photos, models, logs] {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
  }

  public var audio: URL { root.appendingPathComponent("audio") }
  public var notes: URL { root.appendingPathComponent("notes") }
  public var photos: URL { root.appendingPathComponent("photos") }
  public var models: URL { root.appendingPathComponent("models") }
  /// YouTubeから受け取っている途中の音。取り込み終えると消す。
  public var videos: URL { root.appendingPathComponent("videos") }
  public var logs: URL { root.appendingPathComponent("logs") }
  public var database: URL { root.appendingPathComponent("data.sqlite") }
  public var transcriptionModel: URL {
    models.appendingPathComponent("cohere-transcribe-2.0-Q8_0.gguf")
  }
  public var speechModel: URL { models.appendingPathComponent("silero-vad-v6.2-F32.gguf") }
  /// 話者の判定のモデル。OSごとに部品が違うので、モデルも違う。
  public var speakerModel: URL {
    #if os(Windows)
      models.appendingPathComponent("Nemotron-3-Diarization-Q8_0.gguf")
    #else
      models.appendingPathComponent("speaker-diarization")
    #endif
  }
}

/// ノートのMarkdown。
public struct MarkdownNoteStore: NoteStore {
  let directory: URL

  public init(directory: URL) {
    self.directory = directory
  }

  public func save(_ markdown: String, for talk: Talk) throws -> String {
    var attempt = 1
    while true {
      let name = NoteRules.fileName(for: talk, attempt: attempt)
      do {
        try Data(markdown.utf8).write(
          to: directory.appendingPathComponent(name), options: .withoutOverwriting)
        return name
      } catch CocoaError.fileWriteFileExists {
        attempt += 1
      }
    }
  }

  public func read(_ name: String) throws -> String {
    // 記録された名前だけを使い、フォルダの外を読まない
    let url = directory.appendingPathComponent(URL(fileURLWithPath: name).lastPathComponent)
    return String(decoding: try Data(contentsOf: url), as: UTF8.self)
  }
}

/// スライドの写真。
public struct FilePhotoStore: PhotoStore {
  private let directory: URL

  public init(directory: URL) {
    self.directory = directory
  }

  public func save(_ data: Data, format: ImageFormat) throws -> String {
    let name = "\(UUID().uuidString).\(format.fileExtension)"
    try data.write(to: url(name), options: .withoutOverwriting)
    return name
  }

  public func read(_ name: String) throws -> Data { try Data(contentsOf: url(name)) }

  public func delete(_ name: String) throws { try FileManager.default.removeItem(at: url(name)) }

  /// 記録された名前だけを使い、フォルダの外に触れない。
  private func url(_ name: String) -> URL {
    directory.appendingPathComponent(URL(fileURLWithPath: name).lastPathComponent)
  }
}

/// 消した講演のファイルを、Macのゴミ箱に入れる。
public struct TrashDiscarder: FileDiscarder {
  private let folder: KikigakiFolder
  private let trash: @Sendable (URL) throws -> Void

  public init(folder: KikigakiFolder, trash: @escaping @Sendable (URL) throws -> Void = Self.trash)
  {
    self.folder = folder
    self.trash = trash
  }

  public func discard(_ files: DiscardedFiles) throws {
    // 途中で失敗したときに一番大事なものが残るよう、音声を最後にする
    for (directory, names) in [
      (folder.notes, files.notes), (folder.photos, files.photos), (folder.audio, files.audio),
    ] {
      for name in names {
        // 記録された名前だけを使い、フォルダの外に触れない
        let url = directory.appendingPathComponent(URL(fileURLWithPath: name).lastPathComponent)
        guard FileManager.default.fileExists(atPath: url.path) else { continue }
        try trash(url)
      }
    }
  }

  public static func trash(_ url: URL) throws {
    #if os(macOS)
      try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    #elseif os(Windows)
      guard kk_recycle(url.path) else { throw CocoaError(.fileWriteUnknown) }
    #else
      throw CocoaError(.featureUnsupported)
    #endif
  }
}

/// 本人のTailscaleの利用者名。自分だけが読めるファイルに置く。
public struct FileOwnerStore: OwnerStore {
  private let url: URL

  public init(folder: KikigakiFolder) {
    url = folder.root.appendingPathComponent("owner.txt")
  }

  public func load() -> String? {
    guard let data = try? Data(contentsOf: url) else { return nil }
    let login = String(decoding: data, as: UTF8.self)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    return login.isEmpty ? nil : login
  }

  public func save(_ login: String) throws {
    try write(Data(login.utf8))
    // Windowsでは、利用者のフォルダの中はほかの利用者から読めない
    #if !os(Windows)
      try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    #endif
  }

  private func write(_ data: Data) throws {
    #if os(Windows)
      // ウイルス対策のソフトなどが、書いたばかりのファイルを少しの間つかむことがある
      for _ in 0..<10 {
        do {
          return try data.write(to: url, options: .atomic)
        } catch CocoaError.fileWriteNoPermission {
          Thread.sleep(forTimeInterval: 0.05)
        }
      }
    #endif
    try data.write(to: url, options: .atomic)
  }
}

/// 動きと失敗の記録を日ごとのファイルに足す。
public final class FileActivityLog: ActivityLog {
  private let directory: URL
  private let queue = DispatchQueue(label: "kikigaki.log", qos: .utility)

  public init(directory: URL) {
    self.directory = directory
  }

  public func record(_ message: String) {
    let date = Date()
    // 記録の遅れや失敗で、呼び出し元を待たせない
    queue.async { [directory] in
      let formatter = DateFormatter()
      formatter.locale = Locale(identifier: "en_US_POSIX")
      formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
      let time = formatter.string(from: date)
      let url = directory.appendingPathComponent("\(time.prefix(10)).log")
      if !FileManager.default.fileExists(atPath: url.path) {
        try? Data().write(to: url)
      }
      guard let file = try? FileHandle(forWritingTo: url) else { return }
      defer { try? file.close() }
      _ = try? file.seekToEnd()
      try? file.write(contentsOf: Data("\(time) \(message)\n".utf8))
    }
  }
}
