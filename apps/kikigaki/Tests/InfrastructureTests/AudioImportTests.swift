#if os(macOS)
  import AVFoundation
  import Domain
  import TestSupport
  import Testing

  @testable import Infrastructure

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
