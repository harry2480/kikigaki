import Foundation

public protocol ImportRepository: Sendable {
  func add(_ request: ImportRequest) async throws -> PendingImport
  /// 古い順。
  func all() async throws -> [PendingImport]
  /// 始めた回数を1つ増やす。アプリをきちんと終えると0に戻る。
  func begin(_ id: PendingImport.ID) async throws
  /// 変え終えた音を覚え、次からはその後だけを行う。
  func setAudio(_ audio: StoredAudioFile, id: PendingImport.ID) async throws
  /// 講演を加えるのと、取り込みの記録を消すのを一度に行う。途中で落ちても、二重にも欠けもしない。
  /// `keys` は、次に同じ音を入れたときに気づけるように覚える。
  func complete(
    _ id: PendingImport.ID, ranges: [AudioRange], keys: [SourceKey], at date: Date
  ) async throws -> Talk
  func remove(_ id: PendingImport.ID) async throws

  /// 前に取り込んだか、録音した音。`keys` の順に、あるものだけを返す。
  func known(_ keys: [SourceKey]) async throws -> [KnownSource]
  /// この録音の、元の動画の見分け。
  func videoKey(sessionID: Session.ID) async throws -> SourceKey?
  /// `source` と同じ音として覚える。
  func remember(_ keys: [SourceKey], as source: KnownSource) async throws
  /// 終わった録音のうち、変えた後の音の見分けをまだ覚えていないもの。
  func unknownSessions() async throws -> [Session]
}
