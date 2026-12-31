#if os(macOS)
  import Foundation
  import Testing

  @testable import Infrastructure

  @Test("48kHzの音を、長さと高さを保って16kHzにする", arguments: [44_100.0, 48_000, 96_000])
  func convertsSampleRate(rate: Double) throws {
    let converter = try #require(MonoConverter(sampleRate: rate))
    // 440Hzを10秒ぶん、小分けに渡す
    let source = (0..<Int(rate * 10)).map { Float(0.5 * sin(2 * .pi * 440 * Double($0) / rate)) }
    var result: [Int16] = []
    for start in stride(from: 0, to: source.count, by: 4_096) {
      result += converter.convert(Array(source[start..<min(start + 4_096, source.count)]))
    }
    #expect(abs(result.count - 160_000) < 200)
    let crossings = zip(result, result.dropFirst()).count { $0 < 0 && $1 >= 0 }
    #expect(abs(crossings - 4_400) < 10)
    #expect((result.max() ?? 0) > 15_000)
  }

  @Test("録音元の一覧を読める(マイクが無くても失敗しない)")
  func listsSources() {
    #expect(MacCapture().sources().contains { $0.kind == .system })
    #expect(Set(MacCapture().sources().map(\.id)).count == MacCapture().sources().count)
    print("見つかった録音元: \(MacCapture().sources().map(\.name))")
    let microphones = EngineCapture().sources()
    #expect(Set(microphones.map(\.id)).count == microphones.count)
  }
#endif
