#if os(macOS)
  import AVFoundation
  import Domain
  import TestSupport
  import Testing

  @testable import Infrastructure

  extension WAVFileStore {
    fileprivate func adopt(_ upload: URL, endedAt: Date, ffmpeg: URL? = nil) throws
      -> StoredAudioFile
    {
      try adopt([upload], firstEndedAt: endedAt, now: .distantFuture, ffmpeg: ffmpeg)
    }
  }

  @Test("分かれたファイルを、形式が違っても順につなぎ、初めのファイルから時刻を数える")
  func joinsFiles() throws {
    let directory = try TemporaryDirectory()
    let store = try WAVFileStore(directory: directory.url)
    let first = try store.makeUpload(fileName: "1.m4a")
    try writeStereo(to: first, seconds: 2)
    let second = try store.makeUpload(fileName: "2.mkv")
    try Data(repeating: 7, count: 5_000).write(to: second)
    let ended = Date(timeIntervalSince1970: 1_800_000_000)
    // macOSで読めない2つ目だけを、1秒の無音に変える
    let silence = try script("head -c 32000 /dev/zero", "silence", directory)
    let file = try store.adopt(
      [first, second, first], firstEndedAt: ended, now: .distantFuture, ffmpeg: silence)
    let one = try store.adopt(first, endedAt: ended).length
    #expect(file.length.frames == one.frames * 2 + 16_000)
    #expect(abs(file.modifiedAt.timeIntervalSince(ended) - one.seconds - 1) < 0.001)
    func isSilent(at seconds: Double) throws -> Bool {
      let start = AudioPosition(seconds: seconds)
      let range = try #require(AudioRange(start: start, end: .init(frames: start.frames + 1_600)))
      return try store.read(file.name, range: range).allSatisfy { $0 == 0 }
    }
    #expect(try !isSilent(at: 1))
    #expect(try isSilent(at: one.seconds + 0.5))
    #expect(try !isSilent(at: one.seconds + 2))
    // 終わりを未来にしない
    #expect(
      try store.adopt([first, first], firstEndedAt: ended, now: ended, ffmpeg: nil).modifiedAt
        == ended)
    #expect(throws: AudioImportError.inFile(2, .needsConverter)) {
      try store.adopt([first, second], firstEndedAt: ended, now: ended, ffmpeg: nil)
    }
    #expect(try store.repairAll().count == 3)
  }

  @Test("変え終えた割合を0から1まで知らせ、長さが分からない間は知らせない")
  func reportsProgress() throws {
    let directory = try TemporaryDirectory()
    let store = try WAVFileStore(directory: directory.url)
    let first = try store.makeUpload(fileName: "1.m4a")
    try writeStereo(to: first, seconds: 10)
    let second = try store.makeUpload(fileName: "2.mkv")
    try Data(repeating: 7, count: 5_000).write(to: second)
    let silence = try script("head -c 32000 /dev/zero", "silence", directory)
    let seen = Locked<[Double?]>([])
    _ = try store.adopt(
      [first, second, first], firstEndedAt: Date(), now: .distantFuture, ffmpeg: silence
    ) { part in seen.withLock { $0.append(part) } }
    let known = seen.current.compactMap { $0 }
    #expect(known.first == 0)
    #expect(known.count > 4)
    #expect(known == known.sorted())
    #expect(try #require(known.last) > 0.95 && known.allSatisfy { $0 <= 1 })
    #expect(seen.current.contains(nil))
  }

  @Test("44.1kHz、2チャンネルのAACを、録音と同じ形に変えて加える")
  func importsCompressedStereo() throws {
    let directory = try TemporaryDirectory()
    let store = try WAVFileStore(directory: directory.url)
    let upload = try store.makeUpload(fileName: "講演.M4A")
    #expect(upload.pathExtension == "m4a")
    try writeStereo(to: upload, seconds: 5)
    let ended = Date(timeIntervalSince1970: 1_800_000_000)
    let file = try store.adopt(upload, endedAt: ended)
    // 最後の音まで残す
    #expect((5...5.2).contains(file.length.seconds))
    #expect(try store.repairAll().map(\.name) == [file.name])
    let range = try #require(
      AudioRange(start: .init(seconds: 1), end: .init(seconds: 4)))
    let samples = try store.read(file.name, range: range)
    let crossings = zip(samples, samples.dropFirst()).count { $0 < 0 && $1 >= 0 }
    #expect(abs(crossings - 1_320) < 10)
  }

  @Test("動画からは、音だけを取り出す", arguments: [AVFileType.mp4, .mov])
  func importsVideo(_ type: AVFileType) async throws {
    let directory = try TemporaryDirectory()
    let store = try WAVFileStore(directory: directory.url)
    let sound = directory.url.appendingPathComponent("sound.m4a")
    try writeStereo(to: sound, seconds: 3)
    let video = directory.url.appendingPathComponent("video")
    try await writeVideo(to: video, type: type, sound: sound)
    let upload = try store.makeUpload(fileName: type == .mp4 ? "講演.mp4" : "講演.MOV")
    try Data(contentsOf: video).write(to: upload)
    let file = try store.adopt(upload, endedAt: Date(), ffmpeg: nil)
    #expect(abs(file.length.seconds - 3) < 0.2)
    let range = try #require(AudioRange(start: .init(seconds: 1), end: .init(seconds: 2)))
    let samples = try store.read(file.name, range: range)
    #expect(abs(zip(samples, samples.dropFirst()).count { $0 < 0 && $1 >= 0 } - 440) < 5)
  }

  @Test("拡張子が中身と違っても、名前が無くても取り込む", arguments: ["録音.mp3", "録音.wav", "録音"])
  func importsMisnamedFile(_ name: String) throws {
    let directory = try TemporaryDirectory()
    let store = try WAVFileStore(directory: directory.url)
    let source = directory.url.appendingPathComponent("source.m4a")
    try writeStereo(to: source, seconds: 2)
    let upload = try store.makeUpload(fileName: name)
    try Data(contentsOf: source).write(to: upload)
    let file = try store.adopt(upload, endedAt: Date(), ffmpeg: nil)
    #expect(abs(file.length.seconds - 2) < 0.2)
    store.discard(upload)
    #expect(try leftovers(directory).isEmpty)
  }

  @Test("macOSで読めなければffmpegを使い、無ければそう伝える。何も残さない")
  func fallsBackToConverter() throws {
    let directory = try TemporaryDirectory()
    let store = try WAVFileStore(directory: directory.url)
    let upload = try store.makeUpload(fileName: "録画.mkv")
    try Data(repeating: 7, count: 5_000).write(to: upload)
    #expect(throws: AudioImportError.needsConverter) {
      try store.adopt(upload, endedAt: Date(), ffmpeg: nil)
    }
    // ffmpegの代わりに、1秒の音を出すものと、途中で失敗するもの
    let works = try script("head -c 32000 /dev/zero", "works", directory)
    #expect(
      try store.adopt(upload, endedAt: Date(), ffmpeg: works).length == AudioPosition(seconds: 1))
    let fails = try script("head -c 32000 /dev/zero; exit 1", "fails", directory)
    #expect(throws: AudioImportError.unreadable) {
      try store.adopt(upload, endedAt: Date(), ffmpeg: fails)
    }
    store.discard(upload)
    #expect(try leftovers(directory).isEmpty)
    #expect(try store.repairAll().count == 1)
  }

  private func leftovers(_ directory: TemporaryDirectory) throws -> [String] {
    try FileManager.default.contentsOfDirectory(
      atPath: directory.url.appendingPathComponent(".importing").path)
  }

  private func script(_ body: String, _ name: String, _ directory: TemporaryDirectory) throws
    -> URL
  {
    let url = directory.url.appendingPathComponent(name)
    try Data("#!/bin/sh\n\(body)\n".utf8).write(to: url)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    return url
  }

  /// 音に、黒い画面を1秒に1枚付けた動画を書く。
  private func writeVideo(to url: URL, type: AVFileType, sound: URL) async throws {
    let asset = AVURLAsset(url: sound)
    let track = try #require(try await asset.loadTracks(withMediaType: .audio).first)
    let format = try #require(try await track.load(.formatDescriptions).first)
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
    reader.add(output)

    let writer = try AVAssetWriter(outputURL: url, fileType: type)
    let audio = AVAssetWriterInput(
      mediaType: .audio, outputSettings: nil, sourceFormatHint: format)
    let video = AVAssetWriterInput(
      mediaType: .video,
      outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 128, AVVideoHeightKey: 128,
      ])
    let frames = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video)
    writer.add(video)
    writer.add(audio)
    try #require(writer.startWriting() && reader.startReading())
    writer.startSession(atSourceTime: .zero)
    var pixels: CVPixelBuffer?
    CVPixelBufferCreate(nil, 128, 128, kCVPixelFormatType_32BGRA, nil, &pixels)
    let picture = try #require(pixels)
    for second in 0..<3 {
      while !video.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
      frames.append(picture, withPresentationTime: CMTime(value: Int64(second), timescale: 1))
    }
    video.markAsFinished()
    while let buffer = output.copyNextSampleBuffer() {
      while !audio.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
      audio.append(buffer)
    }
    audio.markAsFinished()
    await writer.finishWriting()
    try #require(writer.status == .completed)
  }

  /// 440Hzの音を書く。書き終えるとファイルが閉じる。
  private func writeStereo(to url: URL, seconds: Int) throws {
    let file = try AVAudioFile(
      forWriting: url,
      settings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2,
      ])
    let count = AVAudioFrameCount(seconds * 44_100)
    let buffer = try #require(
      AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: count))
    buffer.frameLength = count
    let channels = try #require(buffer.floatChannelData)
    for frame in 0..<Int(count) {
      let value = Float(0.5 * sin(2 * .pi * 440 * Double(frame) / 44_100))
      channels[0][frame] = value
      channels[1][frame] = value
    }
    try file.write(from: buffer)
  }
#endif
