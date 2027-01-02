import Domain
import Foundation

/// 1つの文に2人の声が入ったときの、文の分け方と、話者の付け直し。
extension KikigakiService {
  /// 見積もった位置に近い、声の切れ目。音を読めなければ、見積もりのまま返す。
  public func quietPoint(
    in id: Segment.ID, near position: AudioPosition
  ) async throws -> AudioPosition {
    guard let segment = try await parts.segments.find([id]).first,
      let talk = try await parts.talks.find(segment.talkID),
      let session = try await parts.sessions.find(talk.sessionID)
    else { throw RepositoryError.notFound }
    guard let estimate = SplitRules.boundary(position, in: segment.range) else {
      throw ServiceError.invalid("この文は短すぎて、分けられません")
    }
    guard let samples = try? parts.audio.read(session.audioFile, range: segment.range) else {
      return estimate
    }
    let start = segment.range.start.frames
    let place = SplitRules.quietest(samples, near: Int(estimate.frames - start))
    return .init(frames: start + Int64(place))
  }

  /// 文を `first` とその残りに分ける。録音と機械の原文は変えず、ノートも作り直さない。後ろの文を返す。
  public func cut(
    _ id: Segment.ID, first: String, base: String, at position: AudioPosition
  ) async throws -> Segment {
    let (first, second) = try await parts.segments.cut(
      id, first: first, base: base, at: position, isTranslationNeeded: TranslationRules.isNeeded)
    await announceSplit(first, [first.id, second.id])
    return second
  }

  /// 分けた文の始まりを動かす。
  public func moveStart(of id: Segment.ID, to position: AudioPosition) async throws {
    let (first, second) = try await parts.segments.moveStart(of: id, to: position)
    for id in [first.id, second.id] { board.add(.segment(id)) }
  }

  /// 分けた文を、前の文につないで1つに戻す。
  public func joinToPrevious(_ id: Segment.ID) async throws {
    let joined = try await parts.segments.joinToPrevious(
      id, isTranslationNeeded: TranslationRules.isNeeded)
    await announceSplit(joined, [joined.id, id])
  }

  private func announceSplit(_ segment: Segment, _ ids: [Segment.ID]) async {
    for id in ids { board.add(.segment(id)) }
    board.add(.talk(segment.talkID))
    for id in ids { await translation.edited(id) }
  }

  /// いくつかの文の話者を替える。ノートは作り直さない。
  public func assign(
    _ speaker: SpeakerChoice, to ids: [Segment.ID], of talkID: Talk.ID
  ) async throws {
    guard !ids.isEmpty else { throw ServiceError.invalid("話者を替える文がありません") }
    var speaker = speaker
    if case .named(let name) = speaker {
      guard let name = Speaker.normalize(name), !name.isEmpty else {
        throw ServiceError.invalid(
          "話者の名前は1文字から\(Speaker.maximumNameLength)文字までで入れてください")
      }
      speaker = .named(name)
    }
    try await parts.speakers.assign(speaker, to: ids, talkID: talkID)
    for id in ids { board.add(.segment(id)) }
    board.add(.talk(talkID))
  }
}
