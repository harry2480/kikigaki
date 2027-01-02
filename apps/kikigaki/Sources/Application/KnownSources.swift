import Domain
import Foundation

/// 前に取り込んだか、録音した音と同じ。
public struct KnownSourceError: Error, Equatable {
  public let source: KnownSource
}

// 同じ音をもう一度文字にする前に気づく。
extension KikigakiService {
  /// 取り込む前のファイルか動画が、前に取り込んだものか。
  public func knownSources(_ keys: [SourceKey]) async throws -> [KnownSource] {
    try await parts.imports.known(keys)
  }

  public func knownVideo(_ url: String) async throws -> KnownSource? {
    guard let link = VideoLink(url) else { return nil }
    return try await parts.imports.known([SourceKey(link)]).first
  }

  /// 受け取る前に分かる範囲で調べる。
  func checkIsNew(_ request: ImportRequest) async throws {
    guard !request.isAgain, let known = try await parts.imports.known(request.keys).first
    else { return }
    throw KnownSourceError(source: known)
  }

  /// 録音と同じ形に変えた音を調べ、その見分けを返す。前からある録音や、名前や形式の違うファイルにも気づける。
  func checkIsNew(_ audio: StoredAudioFile, _ request: ImportRequest) async throws -> SourceKey {
    let key = try key(of: audio.name, audio.length)
    guard !request.isAgain, let known = try await parts.imports.known([key]).first
    else { return key }
    // 次に同じものを入れたときは、受け取る前に気づけるようにする
    try await parts.imports.remember(request.keys, as: known)
    // 変えた音だけを片付ける。前からある録音には触れない
    try parts.discarder.discard(DiscardedFiles(audio: [audio.name]))
    throw KnownSourceError(source: known)
  }

  private func key(of name: String, _ length: AudioPosition) throws -> SourceKey {
    try SourceKey(audioOf: length) { try parts.audio.read(name, range: $0) }
  }

  /// まだ覚えていない録音の音を覚える。この仕組みより前の録音と、ここで録った録音のため。
  func rememberRecordings() async {
    do {
      let sessions = try await parts.imports.unknownSessions()
      guard !sessions.isEmpty else { return }
      let talks = Dictionary(grouping: try await parts.talks.all(), by: \.sessionID)
      for session in sessions {
        guard let talk = talks[session.id]?.min(by: { $0.id < $1.id }),
          let length = try? parts.audio.length(of: session.audioFile), length > .zero,
          let key = try? key(of: session.audioFile, length)
        else { continue }
        try await parts.imports.remember(
          [key],
          as: KnownSource(
            key: key, name: talk.displayName, addedAt: nil, sessionID: session.id,
            talkID: talk.id))
      }
    } catch {
      parts.log.record("録音の見分けを覚えられない: \(describeWithoutContent(error))")
    }
  }
}
