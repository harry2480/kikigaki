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
    #expect(abs(file.length.seconds - 5) < 0.2)
    #expect(try store.repairAll().map(\.name) == [file.name])
    let range = try #require(
      AudioRange(start: .init(seconds: 1), end: .init(seconds: 4)))
    let samples = try store.read(file.name, range: range)
    let crossings = zip(samples, samples.dropFirst()).count { $0 < 0 && $1 >= 0 }
    #expect(abs(crossings - 1_320) < 10)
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
