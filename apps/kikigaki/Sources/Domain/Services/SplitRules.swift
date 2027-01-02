import Foundation

/// 1つの文を2つに分け、また1つに戻す規則。機械の原文は変えず、受け持つ範囲だけを分け合う。
public enum SplitRules {
  /// 分けた文の最も短い長さ。
  static let minimumSeconds = 0.2
  /// 見積もった時刻から、声の切れ目を探す幅。
  static let searchSeconds = 3.0

  /// 分けた文の片方。
  public struct Part: Equatable, Sendable {
    /// 受け持つ機械の文。つなぐと元に戻るよう、端の空白も残す。
    public var machine: String
    /// 機械の文と違うときだけ持つ。
    public var edited: String?
    /// 画面に出す文。
    public var current: String { edited ?? shown(machine) }
  }

  /// 今の文を、初めの `first` とその残りに分ける。どちらかが空になるか、`first` で始まらなければnil。
  public static func cut(_ segment: Segment, first: String) -> (first: Part, second: Part)? {
    guard let machine = segment.partText ?? segment.text, let current = segment.currentText,
      current.hasPrefix(first), machine.count >= 2
    else { return nil }
    let texts = (trim(first), trim(String(current.dropFirst(first.count))))
    guard !texts.0.isEmpty, !texts.1.isEmpty else { return nil }
    let place = min(max(1, place(of: first.count, in: current, from: machine)), machine.count - 1)
    return (
      part(String(machine.prefix(place)), texts.0),
      part(String(machine.dropFirst(place)), texts.1)
    )
  }

  /// 続きの2つを1つに戻す。直した所は残す。
  public static func join(_ first: Segment, _ second: Segment) -> Part? {
    guard let left = first.partText, let right = second.partText,
      let before = first.currentText, let after = second.currentText
    else { return nil }
    let machine = left + right
    guard first.editedText != nil || second.editedText != nil else {
      return .init(machine: machine, edited: nil)
    }
    let hasSpace = left.last?.isWhitespace == true || right.first?.isWhitespace == true
    let gap = hasSpace && !before.isEmpty && !after.isEmpty ? " " : ""
    return part(machine, before + gap + after)
  }

  /// 分け目の位置。どちらの文も短くなりすぎないようにする。短い区間で分けられなければnil。
  public static func boundary(_ position: AudioPosition, in range: AudioRange) -> AudioPosition? {
    let margin = Int64(minimumSeconds * Double(AudioPosition.sampleRate))
    let (low, high) = (range.start.frames + margin, range.end.frames - margin)
    guard low <= high else { return nil }
    return .init(frames: min(max(position.frames, low), high))
  }

  /// 見積もった位置に近い、声の切れ目。語ごとの時刻は無いので、静かさと近さで選ぶ。
  ///
  /// 手元の録音で確かめた値。文字の割合だけの見積もりより、ずれの中央値がおよそ3分の1になる。
  public static func quietest(_ samples: [Int16], near position: Int) -> Int {
    let size = AudioPosition.sampleRate / 50
    let count = samples.count / size
    // 20ミリ秒ごとの音の大きさ。足した値を持ち、まわり0.5秒の平均をすぐ出せるようにする
    var sums = [0.0]
    for frame in 0..<count {
      let power = samples[frame * size..<(frame + 1) * size].reduce(0.0) {
        $0 + Double($1) * Double($1)
      }
      sums.append(sums[frame] + power / Double(size))
    }
    var best: (place: Int, score: Double)?
    for frame in 0..<count {
      let place = frame * size + size / 2
      let distance = Double(abs(place - position)) / Double(AudioPosition.sampleRate)
      // 端は、前後の文との間なので選ばない
      guard distance <= searchSeconds, frame >= 15, frame < count - 15 else { continue }
      let (from, to) = (max(0, frame - 12), min(count, frame + 13))
      let decibels = 10 * log10((sums[to] - sums[from]) / Double(to - from) + 1)
      let score = decibels + 2 * distance
      if best.map({ score < $0.score }) ?? true { best = (place, score) }
    }
    return best?.place ?? position
  }

  public static func shown(_ machine: String) -> String { ProductNames.spell(trim(machine)) }

  private static func part(_ machine: String, _ text: String) -> Part {
    .init(machine: machine, edited: text == shown(machine) ? nil : text)
  }

  private static func trim(_ text: String) -> String {
    text.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// 今の文の `offset` 文字目が、機械の文の何文字目に当たるか。直した所や、つづりを直した名前の分のずれを除く。
  private static func place(of offset: Int, in current: String, from machine: String) -> Int {
    let changes = Array(current).difference(from: Array(machine))
    var inserted: Set<Int> = []
    var removed: Set<Int> = []
    for change in changes {
      switch change {
      case .insert(let offset, _, _): inserted.insert(offset)
      case .remove(let offset, _, _): removed.insert(offset)
      }
    }
    var kept = offset - inserted.count { $0 < offset }
    var place = 0
    while kept > 0 {
      if !removed.contains(place) { kept -= 1 }
      place += 1
    }
    // 直した語句のすぐ後ろで分けたら、元の語句も前に入れる
    if inserted.contains(offset - 1) { while removed.contains(place) { place += 1 } }
    return place
  }
}
