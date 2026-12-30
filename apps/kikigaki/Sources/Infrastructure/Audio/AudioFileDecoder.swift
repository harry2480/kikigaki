import Domain
import Foundation

#if os(macOS)
  import AVFoundation
#endif

/// 音声ファイルを、録音と同じ16kHz、モノラルの音に変える。
enum AudioFileDecoder {
  #if os(macOS)
    /// macOSが読める形式(WAV、M4A、MP3など)を、少しずつ変えて渡す。
    static func decode(_ url: URL, _ receive: ([Int16]) throws -> Void) throws {
      guard let file = try? AVAudioFile(forReading: url),
        let converter = MonoConverter(sampleRate: file.processingFormat.sampleRate),
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 65_536)
      else { throw AudioImportError.unreadable }
      while file.framePosition < file.length {
        do { try file.read(into: buffer) } catch { throw AudioImportError.unreadable }
        guard buffer.frameLength > 0 else { break }
        try receive(converter.convert(EngineCapture.mixDown(buffer)))
      }
    }
  #else
    /// 開発用。録音と同じ形のWAVだけを読む。
    static func decode(_ url: URL, _ receive: ([Int16]) throws -> Void) throws {
      let file = try FileHandle(forReadingFrom: url)
      defer { try? file.close() }
      let expected = WAVHeader.make(dataBytes: 0)
      guard let header = try file.read(upToCount: WAVHeader.size), header.count == WAVHeader.size,
        header[8..<WAVHeader.dataSizeOffset] == expected[8..<WAVHeader.dataSizeOffset]
      else { throw AudioImportError.unreadable }
      while let data = try file.read(upToCount: 65_536), !data.isEmpty {
        try receive(
          data.withUnsafeBytes { raw in
            (0..<data.count / 2).map {
              Int16(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self))
            }
          })
      }
    }
  #endif
}

extension WAVFileStore: AudioImporter {
  /// 受け取りと変換の途中のファイル。録音の修復の対象にならない場所に置く。
  private var importing: URL { directory.appendingPathComponent(".importing") }

  public func makeUpload(fileName: String) throws -> URL {
    try FileManager.default.createDirectory(at: importing, withIntermediateDirectories: true)
    // 名前は使わず、形式を表す短い英数字だけを残す
    let suffix = URL(fileURLWithPath: fileName).pathExtension.lowercased()
      .filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(5)
    let url = importing.appendingPathComponent("\(UUID().uuidString).\(suffix)")
    try Data().write(to: url, options: .withoutOverwriting)
    return url
  }

  public func discard(_ upload: URL) {
    try? FileManager.default.removeItem(at: upload)
  }

  public func adopt(_ upload: URL, endedAt: Date) throws -> StoredAudioFile {
    let converted = importing.appendingPathComponent("\(UUID().uuidString).converted")
    try WAVHeader.make(dataBytes: 0).write(to: converted, options: .withoutOverwriting)
    defer { try? FileManager.default.removeItem(at: converted) }
    let file = try FileHandle(forWritingTo: converted)
    var bytes = 0
    do {
      defer { try? file.close() }
      try file.seekToEnd()
      try AudioFileDecoder.decode(upload) { samples in
        let data = samples.map(\.littleEndian).withUnsafeBytes { Data($0) }
        bytes += data.count
        guard bytes <= Int(UInt32.max) - WAVHeader.size else { throw AudioImportError.tooLong }
        try file.write(contentsOf: data)
      }
      try file.synchronize()
    }
    guard bytes > 0 else { throw AudioImportError.unreadable }
    _ = try Self.repair(converted, dataBytes: bytes)
    try FileManager.default.setAttributes(
      [.modificationDate: endedAt], ofItemAtPath: converted.path)

    let length = AudioPosition(frames: Int64(bytes / WAVHeader.bytesPerFrame))
    let base = Self.nameFormatter.string(from: endedAt.addingTimeInterval(-length.seconds))
    var attempt = 0
    while true {
      let name = attempt == 0 ? "\(base)-import.wav" : "\(base)-import-\(attempt).wav"
      let url = directory.appendingPathComponent(name)
      if FileManager.default.fileExists(atPath: url.path) {
        attempt += 1
        continue
      }
      // 変換し終えたファイルだけを、同じディスクの中で一度に移す
      try FileManager.default.moveItem(at: converted, to: url)
      return StoredAudioFile(name: name, length: length, modifiedAt: endedAt)
    }
  }

  /// 前の起動で受け取りの途中だったものを片付ける。録音した音声は含まない。
  func removeUnfinishedImports() {
    try? FileManager.default.removeItem(at: importing)
  }
}
