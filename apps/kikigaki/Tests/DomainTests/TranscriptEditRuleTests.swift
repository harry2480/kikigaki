import Domain
import Testing

@Test("直した文は1行にし、空と長すぎる文は受けない")
func normalizeEdit() {
  #expect(TranscriptEdit.normalize("  Hello\r\n\n world ") == "Hello world")
  #expect(TranscriptEdit.normalize(" \n ") == nil)
  let longest = String(repeating: "あ", count: TranscriptEdit.maximumLength)
  #expect(TranscriptEdit.normalize(longest) == longest)
  #expect(TranscriptEdit.normalize(longest + "あ") == nil)
}
