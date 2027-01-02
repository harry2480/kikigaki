import Domain
import Testing

@Suite("取り込んだ音の見分け")
struct SourceKeyTests {
  private func key(_ samples: [Int16]) -> SourceKey {
    SourceKey(audioOf: AudioPosition(frames: Int64(samples.count))) {
      Array(samples[Int($0.start.frames)..<Int($0.end.frames)])
    }
  }

  @Test("同じ音なら同じ、長さか中身が違えば違う値になる", arguments: [1, 4_096, 5_000, 1_000_000])
  func audio(count: Int) {
    let samples = (0..<count).map { Int16(truncatingIfNeeded: $0 &* 7_919) }
    #expect(key(samples) == key(samples))
    #expect(key(samples) != key(samples + [0]))
    for index in [0, count - 1] {
      var other = samples
      other[index] ^= 1
      #expect(key(samples) != key(other))
    }
  }

  @Test("長い音でも、読むのは一部だけ")
  func readsLittle() {
    var read = 0
    _ = SourceKey(audioOf: AudioPosition(seconds: 36_000)) { range in
      read += Int(range.end.frames - range.start.frames)
      return []
    }
    #expect(read == 64 * 4_096)
  }

  @Test("画面から届く見分けは、決まった形だけを受け取る")
  func file() {
    let digest = String(repeating: "0a", count: 32)
    #expect(SourceKey(fileDigest: digest)?.rawValue == "file:\(digest)")
    for text in ["", "0a", digest.uppercased(), digest + "0", String(repeating: "g", count: 64)] {
      #expect(SourceKey(fileDigest: text) == nil)
    }
  }

  @Test("YouTubeの音なら元の動画を開ける。分けた講演では、その始まりの所を開く")
  func videoURL() throws {
    let link = try #require(VideoLink(id: "abcDEF_-123"))
    #expect(SourceKey(link).videoURL(at: 0) == link.url)
    #expect(SourceKey(link).videoURL(at: 3_725.6) == "\(link.url)&t=3725s")
    #expect(SourceKey(broadcast: link).videoURL(at: 3_725.6) == link.url)
    #expect(SourceKey(rawValue: "file:abcDEF_-123").videoURL(at: 0) == nil)
    #expect(SourceKey(rawValue: "youtube:x").videoURL(at: 0) == nil)
  }
}
