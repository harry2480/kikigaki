import Testing

@testable import Domain

@Test("録音の状態は3つで、要件定義の呼び方で表す")
func recordingStateLabels() {
  #expect(RecordingState.allCases.map(\.label) == ["停止中", "録音中", "一時停止中"])
}
