import Domain
import Foundation

#if os(macOS)
  import AudioToolbox
#endif

/// 音声ファイルを、録音と同じ16kHz、モノラルの音に変える。
enum AudioFileDecoder {
  #if os(macOS)
    /// macOSが読める形式(WAV、M4A、MP3、MP4など)を、少しずつ変えて渡す。
    ///
    /// `AVAudioFile` は、読めない中身のMP4でSwiftから受け止められない例外を出し、アプリごと落ちる。
    static func decode(
      _ url: URL, onProgress: (Double?) -> Void = { _ in }, _ receive: ([Int16]) throws -> Void
    ) throws {
      var opened: ExtAudioFileRef?
      guard ExtAudioFileOpenURL(url as CFURL, &opened) == noErr, let file = opened
      else { throw AudioImportError.unreadable }
      defer { ExtAudioFileDispose(file) }

      var source = AudioStreamBasicDescription()
      var size = UInt32(MemoryLayout.size(ofValue: source))
      guard
        ExtAudioFileGetProperty(file, kExtAudioFileProperty_FileDataFormat, &size, &source)
          == noErr, source.mSampleRate > 0, (1...64).contains(source.mChannelsPerFrame),
        let converter = MonoConverter(sampleRate: source.mSampleRate)
      else { throw AudioImportError.unreadable }
      let channels = Int(source.mChannelsPerFrame)
      let bytesPerFrame = UInt32(channels * MemoryLayout<Float>.size)
      var client = AudioStreamBasicDescription(
        mSampleRate: source.mSampleRate, mFormatID: kAudioFormatLinearPCM,
        mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
        mBytesPerPacket: bytesPerFrame, mFramesPerPacket: 1, mBytesPerFrame: bytesPerFrame,
        mChannelsPerFrame: source.mChannelsPerFrame, mBitsPerChannel: 32, mReserved: 0)
      guard
        ExtAudioFileSetProperty(
          file, kExtAudioFileProperty_ClientDataFormat,
          UInt32(MemoryLayout.size(ofValue: client)), &client) == noErr
      else { throw AudioImportError.unreadable }

      // 表示に使うだけなので、分からなくても続ける
      var length: Int64 = 0
      size = UInt32(MemoryLayout.size(ofValue: length))
      if ExtAudioFileGetProperty(file, kExtAudioFileProperty_FileLengthFrames, &size, &length)
        != noErr
      {
        length = 0
      }

      let capacity = 65_536
      var samples = [Float](repeating: 0, count: capacity * channels)
      var read = 0
      var written = 0
      while true {
        var frames = UInt32(capacity)
        let status = samples.withUnsafeMutableBytes { raw in
          var list = AudioBufferList(
            mNumberBuffers: 1,
            mBuffers: AudioBuffer(
              mNumberChannels: UInt32(channels), mDataByteSize: UInt32(raw.count),
              mData: raw.baseAddress))
          return ExtAudioFileRead(file, &frames, &list)
        }
        guard status == noErr else { throw AudioImportError.unreadable }
        guard frames > 0 else {
          // 変換の中に残っている最後の音を無音で押し出し、元の長さで切る
          let tail = converter.convert(
            [Float](repeating: 0, count: Int(source.mSampleRate / 5)))
          let expected = Int(
            (Double(read) * Double(AudioPosition.sampleRate) / source.mSampleRate).rounded())
          try receive(Array(tail.prefix(max(0, expected - written))))
          return
        }
        let mono = (0..<Int(frames)).map { frame in
          var sum: Float = 0
          for channel in 0..<channels { sum += samples[frame * channels + channel] }
          return sum / Float(channels)
        }
        let converted = converter.convert(mono)
        read += Int(frames)
        written += converted.count
        try receive(converted)
        onProgress(length > 0 ? min(1, Double(read) / Double(length)) : nil)
      }
    }
  #else
    /// 録音と同じ形のWAVだけを読む。ほかの形式は、下のffmpegに任せる。
    static func decode(
      _ url: URL, onProgress: (Double?) -> Void = { _ in }, _ receive: ([Int16]) throws -> Void
    ) throws {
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

  /// OSの部品で読めない形式(MacならMKV、WebM、WMAなど)を、導入済みのffmpegで変えて渡す。
  static func decode(
    _ url: URL, with ffmpeg: URL, timeout: TimeInterval = 1_800,
    _ receive: ([Int16]) throws -> Void
  ) throws {
    let process = Process()
    process.executableURL = ffmpeg
    process.arguments = [
      // ファイルの中に別の場所が書かれていても、通信させない
      "-nostdin", "-v", "error", "-protocol_whitelist", "file", "-i", url.path,
      "-map", "0:a:0", "-ac", "1", "-ar", String(AudioPosition.sampleRate),
      "-f", "s16le", "-protocol_whitelist", "pipe", "pipe:1",
    ]
    process.environment = ExecutableFinder.environment()
    let output = Pipe()
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    do { try process.run() } catch { throw AudioImportError.unreadable }
    let watchdog = DispatchWorkItem { if process.isRunning { process.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: watchdog)
    defer {
      watchdog.cancel()
      if process.isRunning { process.terminate() }
    }
    var rest = Data()
    while let data = try output.fileHandleForReading.read(upToCount: 65_536), !data.isEmpty {
      rest.append(data)
      let count = rest.count / 2
      try receive(
        rest.withUnsafeBytes { raw in
          (0..<count).map {
            Int16(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self))
          }
        })
      rest = Data(rest.dropFirst(count * 2))
    }
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw AudioImportError.unreadable }
  }
}

extension WAVFileStore: AudioImporter {
  /// 0.3秒。音声ではないものを読むと、一瞬の音になることがある。
  private static let minimumImportBytes =
    AudioPosition.sampleRate * WAVHeader.bytesPerFrame * 3 / 10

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

  public func upload(named name: String) -> URL {
    // 記録された名前だけを使い、フォルダの外に触れない
    importing.appendingPathComponent(URL(fileURLWithPath: name).lastPathComponent)
  }

  public func discard(_ upload: URL) {
    try? FileManager.default.removeItem(at: upload)
  }

  public func discardUploads(except names: Set<String>) {
    let files = try? FileManager.default.contentsOfDirectory(
      at: importing, includingPropertiesForKeys: nil)
    for file in files ?? [] where !names.contains(file.lastPathComponent) { discard(file) }
  }

  public func adopt(
    _ uploads: [URL], firstEndedAt: Date, now: Date, onProgress: (Double?) -> Void
  ) throws -> StoredAudioFile {
    try adopt(
      uploads, firstEndedAt: firstEndedAt, now: now,
      ffmpeg: ExecutableFinder.find(ExecutableFinder.ffmpegCandidates), onProgress: onProgress)
  }

  func adopt(
    _ uploads: [URL], firstEndedAt: Date, now: Date, ffmpeg: URL?,
    onProgress: (Double?) -> Void = { _ in }
  ) throws -> StoredAudioFile {
    try FileManager.default.createDirectory(at: importing, withIntermediateDirectories: true)
    let converted = importing.appendingPathComponent("\(UUID().uuidString).converted")
    try WAVHeader.make(dataBytes: 0).write(to: converted, options: .withoutOverwriting)
    defer { try? FileManager.default.removeItem(at: converted) }
    var bytes = 0
    var firstBytes = 0
    // 大きいファイルほど時間がかかるとみなして、全体の割合を出す
    let sizes = uploads.map {
      Double((try? $0.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
    }
    let whole = max(1, sizes.reduce(0, +))
    var finished = 0.0
    onProgress(0)
    for (index, upload) in uploads.enumerated() {
      do {
        bytes += try convert(upload, to: converted, after: bytes, ffmpeg: ffmpeg) { part in
          onProgress(part.map { (finished + $0 * sizes[index]) / whole })
        }
        finished += sizes[index]
      } catch let error as AudioImportError where uploads.count > 1 {
        throw AudioImportError.inFile(index + 1, error)
      }
      if index == 0 { firstBytes = bytes }
    }
    guard bytes > 0 else { throw AudioImportError.unreadable }
    // 分かれたファイルは続けて録ったものとみなし、初めのファイルから時刻を数える
    let rest = AudioPosition(frames: Int64((bytes - firstBytes) / WAVHeader.bytesPerFrame))
    let endedAt = min(firstEndedAt.addingTimeInterval(rest.seconds), now)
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

  private func convert(
    _ upload: URL, to url: URL, after offset: Int, ffmpeg: URL?, onProgress: (Double?) -> Void
  ) throws -> Int {
    do {
      return try write(to: url, after: offset) { receive in
        try withMatchingExtension(upload) {
          try AudioFileDecoder.decode($0, onProgress: onProgress, receive)
        }
      }
    } catch AudioImportError.unreadable {
      guard let ffmpeg else { throw AudioImportError.needsConverter }
      onProgress(nil)
      return try write(to: url, after: offset) {
        try AudioFileDecoder.decode(upload, with: ffmpeg, $0)
      }
    }
  }

  /// `offset` までの音の後に変えた音を書き、足した大きさを返す。前に途中まで書いた音は捨てる。
  /// 音が無ければ読めなかったとみなす。
  private func write(
    to url: URL, after offset: Int, _ decode: (_ receive: ([Int16]) throws -> Void) throws -> Void
  ) throws -> Int {
    let file = try FileHandle(forWritingTo: url)
    defer { try? file.close() }
    try file.truncate(atOffset: UInt64(WAVHeader.size + offset))
    try file.seekToEnd()
    var bytes = 0
    try decode { samples in
      try Task.checkCancellation()
      let data = samples.map(\.littleEndian).withUnsafeBytes { Data($0) }
      bytes += data.count
      guard offset + bytes <= Int(UInt32.max) - WAVHeader.size else {
        throw AudioImportError.tooLong
      }
      try file.write(contentsOf: data)
    }
    guard bytes >= Self.minimumImportBytes else { throw AudioImportError.unreadable }
    try file.synchronize()
    return bytes
  }

  /// 拡張子が中身と違えば、読む間だけ、中身に合う別の名前を付ける。
  private func withMatchingExtension(_ upload: URL, _ read: (URL) throws -> Void) throws {
    let file = try FileHandle(forReadingFrom: upload)
    defer { try? file.close() }
    let head = try file.read(upToCount: AudioFormatRules.headBytes) ?? Data()
    guard !AudioFormatRules.isCutShortByMac(head: head) else { throw AudioImportError.unreadable }
    #if os(macOS)
      let matching = AudioFormatRules.fileExtension(head: head)
    #else
      // 名前を見ずに読むので、付け直さない
      let matching: String? = nil
    #endif
    guard let matching, matching != upload.pathExtension else { return try read(upload) }
    let link = importing.appendingPathComponent("\(UUID().uuidString).\(matching)")
    try FileManager.default.linkItem(at: upload, to: link)
    defer { try? FileManager.default.removeItem(at: link) }
    try read(link)
  }
}
