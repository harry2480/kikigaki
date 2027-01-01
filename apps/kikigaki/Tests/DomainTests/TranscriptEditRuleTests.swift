import Domain
import Testing

@Test("直した文の改行と字下げは残し、空と長すぎる文は受けない")
func normalizeEdit() {
  #expect(TranscriptEdit.normalize(" # 題\r\n\n\n\n- 一 \n  - 二\n") == "# 題\n\n- 一\n  - 二")
  #expect(TranscriptEdit.normalize(" \n ") == nil)
  let longest = String(repeating: "あ", count: TranscriptEdit.maximumLength)
  #expect(TranscriptEdit.normalize(longest) == longest)
  #expect(TranscriptEdit.normalize(longest + "あ") == nil)
}
