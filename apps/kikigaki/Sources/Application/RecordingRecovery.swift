import Domain
import Foundation

/// 起動時に、途中で落ちた録音を直し、終わっていない処理を順番待ちに戻す。
/// 録音は再開しない。
public struct RecordingRecovery: Sendable {
  private let store: any AudioFileStore
  private let repositories: RecordLedger.Repositories
  private let interruptedWork: any InterruptedWorkRepository
  private let makeDetector: @Sendable () async throws -> any SpeechDetector

  public init(
    store: any AudioFileStore, repositories: RecordLedger.Repositories,
    interruptedWork: any InterruptedWorkRepository,
    makeDetector: @escaping @Sendable () async throws -> any SpeechDetector
  ) {
    self.store = store
    self.repositories = repositories
    self.interruptedWork = interruptedWork
    self.makeDetector = makeDetector
  }

  /// 途中でまた落ちても、もう一度実行すれば続きから直せる。録音を始める前に呼ぶ。
  public func run() async throws {
    try await interruptedWork.requeueInterrupted()
    let files = try store.repairAll()
    let sessions = try await repositories.sessions.all()
    let known = Dictionary(uniqueKeysWithValues: sessions.map { ($0.audioFile, $0) })
    let talks = Dictionary(grouping: try await repositories.talks.all(), by: \.sessionID)

    for file in files where file.length > .zero {
      if let session = known[file.name] {
        guard session.endedAt == nil else { continue }
        try await finish(session, file: file, talks: talks[session.id] ?? [])
      } else {
        // DBに書けないまま落ちた録音。音声は残っているので、記録を作る
        let session = try await repositories.sessions.create(
          startedAt: file.modifiedAt.addingTimeInterval(-file.length.seconds),
          microphone: "不明", audioFile: file.name)
        try await finish(session, file: file, talks: [])
      }
    }
    // 音が1つも残っていない録音も、録音中のままにしない
    let readable = Set(files.filter { $0.length > .zero }.map(\.name))
    for session in sessions where session.endedAt == nil && !readable.contains(session.audioFile) {
      for talk in talks[session.id] ?? [] where talk.end == nil {
        try await repositories.talks.end(talk.id, at: talk.start)
      }
      try await repositories.sessions.end(session.id, at: session.startedAt)
    }
  }

  private func finish(_ session: Session, file: StoredAudioFile, talks: [Talk]) async throws {
    var open = talks.first { $0.end == nil }
    if open == nil {
      let end = talks.compactMap(\.end).max() ?? .zero
      if end < file.length {
        open = try await repositories.talks.create(
          sessionID: session.id, name: "", language: .auto, start: end,
          startedAt: date(of: end, in: file))
      }
    }
    if let talk = open {
      try await queueRest(of: talk, in: file)
      try await repositories.talks.end(talk.id, at: max(talk.start, file.length))
    }
    try await repositories.sessions.end(session.id, at: file.modifiedAt)
  }

  /// 最後の区間より後ろの、まだ区切っていない音を区切り直す。
  private func queueRest(of talk: Talk, in file: StoredAudioFile) async throws {
    let last = try await repositories.segments.all(talkID: talk.id).map(\.range.end).max()
    var position = last ?? talk.start
    var cutter = SpeechCutter(detector: try? await makeDetector())
    while position < file.length {
      let end = min(file.length, AudioPosition(seconds: position.seconds + 10))
      guard let range = AudioRange(start: position, end: end) else { break }
      let samples = try store.read(file.name, range: range)
      for cut in await cutter.add(samples, at: position).ranges {
        try await append(cut, talk: talk, file: file)
      }
      position = end
    }
    if let cut = cutter.finish(at: file.length) {
      try await append(cut, talk: talk, file: file)
    }
  }

  private func append(_ range: AudioRange, talk: Talk, file: StoredAudioFile) async throws {
    _ = try await repositories.segments.append(
      talkID: talk.id, range: range, startedAt: date(of: range.start, in: file))
  }

  /// 最後に音が書かれた時刻からさかのぼる。一時停止を挟んでいれば、その前の時刻は目安になる。
  private func date(of position: AudioPosition, in file: StoredAudioFile) -> Date {
    file.modifiedAt.addingTimeInterval(position.seconds - file.length.seconds)
  }
}
