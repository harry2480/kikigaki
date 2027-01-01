import Testing

@testable import Application

@Test("返事を、答えと続きの質問の候補に分ける")
func answerText() {
  let long = String(repeating: "長", count: 61)
  let split = AnswerText(
    "答え\n\n- 根拠\n\n@@@続きの質問@@@\n- 1つ目?\n2. 2つ目?\n- 1つ目?\n- \(long)\n\n・3つ目?\n- 4つ目?")
  #expect(split.answer == "答え\n\n- 根拠")
  #expect(split.suggestions == ["1つ目?", "2つ目?", "3つ目?"])
  #expect(AnswerText("答えだけ").suggestions.isEmpty)
  #expect(AnswerText("答えだけ").answer == "答えだけ")
  #expect(AnswerText("@@@続きの質問@@@\n- 次").answer.isEmpty)
  // 候補の数字は、番号と間違えない
  #expect(AnswerText("a\n@@@続きの質問@@@\n- 40分は何の時間?").suggestions == ["40分は何の時間?"])
}

@Test("書きかけの返事に、区切りの行を出さない")
func answerTextDraft() {
  let answer = "答え @@ です\n"
  for end in AnswerText.mark.indices {
    #expect(AnswerText.shown(answer + AnswerText.mark[...end]) == answer)
  }
  #expect(AnswerText.shown(answer + AnswerText.mark + "\n- 次") == answer)
  #expect(AnswerText.shown("答え @") == "答え @")
  #expect(AnswerText.shown("") == "")
}
