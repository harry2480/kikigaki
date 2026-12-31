/// 話者の判定の結果を、文に付ける規則。
public enum SpeakerRules {
  /// 区間ごとの話者の番号。分からない区間は入れない。`segments` は音声の順に渡す。
  ///
  /// 区間の中で一番長く話している人にする。声が無い区間は、前後が同じ話者のときだけその人にする。
  public static func assign(_ segments: [Segment], _ turns: [SpeakerTurn]) -> [Segment.ID: Int] {
    // 声ではなかったとみなして隠している区間には付けない
    let spoken = segments.filter { $0.currentText != "" }
    var voices = spoken.map { mainVoice(in: $0.range, turns) }
    let heard = voices
    var index = 0
    while index < heard.count {
      guard heard[index] == nil else {
        index += 1
        continue
      }
      let next = heard[index...].firstIndex { $0 != nil } ?? heard.count
      if index > 0, next < heard.count, heard[index - 1] == heard[next] {
        for gap in index..<next { voices[gap] = heard[next] }
      }
      index = next
    }

    var numbers: [String: Int] = [:]
    var result: [Segment.ID: Int] = [:]
    for (segment, voice) in zip(spoken, voices) {
      guard let voice else { continue }
      let number = numbers[voice] ?? numbers.count + 1
      numbers[voice] = number
      result[segment.id] = number
    }
    return result
  }

  private static func mainVoice(in range: AudioRange, _ turns: [SpeakerTurn]) -> String? {
    var lengths: [String: Int64] = [:]
    for turn in turns {
      let length =
        min(range.end.frames, turn.range.end.frames)
        - max(range.start.frames, turn.range.start.frames)
      if length > 0 { lengths[turn.voice, default: 0] += length }
    }
    // 同じ長さのときも、いつも同じ結果にする
    return lengths.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
  }

  /// ノートと質問に添える名前。1人だけで名前も無ければ、添えても役に立たないので空にする。
  public static func names(_ speakers: [Speaker]) -> [Int: String] {
    guard speakers.count > 1 || speakers.contains(where: { !$0.name.isEmpty }) else { return [:] }
    return Dictionary(
      speakers.map { ($0.number, $0.displayName) }, uniquingKeysWith: { first, _ in first })
  }
}
