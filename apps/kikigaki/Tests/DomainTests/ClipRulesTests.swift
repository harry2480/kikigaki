import Domain
import Testing

@Test("スマホに渡す音は、求めた所の少し前から文の終わりまでで、講演の外と長すぎる分は含まない")
func clipRange() {
  func range(_ start: Double, _ end: Double) -> AudioRange? {
    AudioRange(start: .init(seconds: start), end: .init(seconds: end))
  }
  let talk = range(100, 300)!
  let segments = [range(100, 110)!, range(112, 120)!, range(150, 290)!, range(295, 300)!]
  func clip(_ seconds: Double) -> AudioRange? {
    ClipRules.range(at: .init(seconds: seconds), segments: segments, talk: talk)
  }
  #expect(clip(112) == range(111, 121))
  #expect(clip(116) == range(115, 121))
  // 講演の初めと終わりを越えない
  #expect(clip(100) == range(100, 111))
  #expect(clip(298) == range(297, 300))
  #expect(clip(160) == range(159, 199))
  // 文の間、講演の外
  #expect(clip(111) == nil)
  #expect(clip(99) == nil)
  #expect(clip(400) == nil)
}
