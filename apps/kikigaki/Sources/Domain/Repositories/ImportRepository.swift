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
  func complete(_ id: PendingImport.ID, ranges: [AudioRange]) async throws -> Talk
  func remove(_ id: PendingImport.ID) async throws
}
