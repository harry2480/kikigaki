import Domain
import Foundation

/// audioフォルダのWAVファイル。
public struct WAVFileStore: AudioFileStore {
  let directory: URL

  public init(directory: URL) throws {
    self.directory = directory
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  }

  public func create(at date: Date) throws -> any AudioFileWriter {
    let base = Self.nameFormatter.string(from: date)
    // 同じ秒に始めた録音があっても、前の音声を上書きしない
    var suffix = 0
    while true {
      let name = suffix == 0 ? "\(base).wav" : "\(base)-\(suffix).wav"
      let url = directory.appendingPathComponent(name)
      do {
        try WAVHeader.make(dataBytes: 0).write(to: url, options: .withoutOverwriting)
        return try WAVFileWriter(url: url)
      } catch CocoaError.fileWriteFileExists {
        suffix += 1
      }
    }
  }

  public func read(_ name: String, range: AudioRange) throws -> [Int16] {
    let file = try FileHandle(forReadingFrom: directory.appendingPathComponent(name))
    defer { try? file.close() }
    let bytes = Int(range.end.frames - range.start.frames) * WAVHeader.bytesPerFrame
    let offset = Int(range.start.frames) * WAVHeader.bytesPerFrame + WAVHeader.size
    try file.seek(toOffset: UInt64(offset))
    guard let data = try file.read(upToCount: bytes), data.count == bytes else {
      throw AudioStoreError.incomplete
    }
    return data.withUnsafeBytes { raw in
      (0..<bytes / 2).map {
        Int16(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self))
      }
    }
  }

  public func length(of name: String) throws -> AudioPosition {
    let url = directory.appendingPathComponent(name)
    guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
      let bytes = WAVHeader.dataBytes(fileSize: size)
    else { throw AudioStoreError.incomplete }
    return AudioPosition(frames: Int64(bytes / WAVHeader.bytesPerFrame))
  }

  public func repairAll() throws -> [StoredAudioFile] {
    let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
    let urls = try FileManager.default
      .contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))
      .filter { $0.pathExtension == "wav" }
      .sorted { $0.lastPathComponent < $1.lastPathComponent }
    return try urls.compactMap { url in
      let values = try url.resourceValues(forKeys: keys)
      guard let fileSize = values.fileSize, let modifiedAt = values.contentModificationDate,
        let dataBytes = WAVHeader.dataBytes(fileSize: fileSize)
      else { return nil }
      if try Self.repair(url, dataBytes: dataBytes) {
        // 直した時刻ではなく、最後に音が書かれた時刻を残す
        try FileManager.default.setAttributes(
          [.modificationDate: modifiedAt], ofItemAtPath: url.path)
      }
      return StoredAudioFile(
        name: url.lastPathComponent,
        length: AudioPosition(frames: Int64(dataBytes / WAVHeader.bytesPerFrame)),
        modifiedAt: modifiedAt)
    }
  }

  /// 長さの欄だけを直す。直す必要が無ければfalse。
  static func repair(_ url: URL, dataBytes: Int) throws -> Bool {
    let file = try FileHandle(forUpdating: url)
    defer { try? file.close() }
    guard let header = try file.read(upToCount: WAVHeader.size), header.starts(with: "RIFF".utf8)
    else { return false }
    let sizes = WAVHeader.sizes(dataBytes: dataBytes)
    let dataSize = WAVHeader.littleEndian(sizes.data)
    let riffSize = WAVHeader.littleEndian(sizes.riff)
    if header.suffix(4) == dataSize,
      header[WAVHeader.riffSizeOffset..<WAVHeader.riffSizeOffset + 4] == riffSize
    {
      return false
    }
    try file.seek(toOffset: UInt64(WAVHeader.riffSizeOffset))
    try file.write(contentsOf: riffSize)
    try file.seek(toOffset: UInt64(WAVHeader.dataSizeOffset))
    try file.write(contentsOf: dataSize)
    try file.synchronize()
    return true
  }

  /// 名前は録音を始めた時刻。
  static var nameFormatter: DateFormatter {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyyMMdd-HHmmss"
    return formatter
  }
}

/// 録音中の音を追記し、数秒ごとにディスクへ書き出す。
actor WAVFileWriter: AudioFileWriter {
  nonisolated let name: String
  private let url: URL
  private let file: FileHandle
  private var writtenBytes = 0
  private var unwritten = Data()
  private var unsyncedBytes = 0
  /// 2秒ぶん。
  private static let syncBytes = 2 * AudioPosition.sampleRate * WAVHeader.bytesPerFrame

  init(url: URL) throws {
    self.url = url
    name = url.lastPathComponent
    file = try FileHandle(forWritingTo: url)
  }

  var isFailing: Bool { !unwritten.isEmpty }

  func append(_ samples: [Int16]) -> AudioPosition {
    samples.map(\.littleEndian).withUnsafeBytes { unwritten.append(contentsOf: $0) }
    try? writePending()
    if unsyncedBytes >= Self.syncBytes, (try? file.synchronize()) != nil {
      unsyncedBytes = 0
    }
    let bytes = writtenBytes + unwritten.count
    return AudioPosition(frames: Int64(bytes / WAVHeader.bytesPerFrame))
  }

  func close() throws {
    try writePending()
    _ = try WAVFileStore.repair(url, dataBytes: writtenBytes)
    try file.close()
  }

  private func writePending() throws {
    guard !unwritten.isEmpty else { return }
    // 前の書き込みが途中で失敗していても、正しい場所から書き直す
    try file.seek(toOffset: UInt64(WAVHeader.size + writtenBytes))
    try file.write(contentsOf: unwritten)
    writtenBytes += unwritten.count
    unsyncedBytes += unwritten.count
    unwritten.removeAll()
  }
}
