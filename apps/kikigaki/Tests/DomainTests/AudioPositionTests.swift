import Testing

@testable import Domain

@Test("位置は標本の数と秒を行き来できる")
func positionConversion() {
  #expect(AudioPosition(seconds: 1.5).frames == 24_000)
  #expect(AudioPosition(frames: 8_000).seconds == 0.5)
  #expect(AudioPosition(seconds: -1) == .zero)
}

@Test("終わりが始まり以前の区間は作れない")
func emptyRange() {
  let one = AudioPosition(seconds: 1)
  #expect(AudioRange(start: one, end: one) == nil)
  #expect(AudioRange(start: one, end: .zero) == nil)
  #expect(AudioRange(start: .zero, end: one)?.seconds == 1)
}
