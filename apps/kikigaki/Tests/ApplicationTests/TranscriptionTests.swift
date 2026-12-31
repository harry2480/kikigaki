import Domain
import Foundation
import Infrastructure
import TestSupport
import Testing

@testable import Application

/// 音の長さをそのまま文にする、代わりの文字起こし。
final class FakeTranscriber: Transcriber {
  let failures = Locked<[any Error]>([])
  let languages = Locked<[SpeechLanguage]>([])
  let unloadCount = Locked(0)

  func transcribe(_ samples: [Int16], language: SpeechLanguage) async throws -> String {
    languages.withLock { $0.append(language) }
    if let error = failures.withLock({ $0.isEmpty ? nil : $0.removeFirst() }) { throw error }
    return " \(samples.count / 16_000)秒 "
  }

  func prepare() async throws {}

  func draft(_ samples: [Int16], language: SpeechLanguage) async throws -> String { "" }

  func unload() async { unloadCount.withLock { $0 += 1 } }
}

@Suite("文字起こしの待ち行列")
struct TranscriptionTests {
  let fixture: RecordingFixture
  let transcriber = FakeTranscriber()
  let changes = Locked<[TranscriptionWorker.Change]>([])
  let worker: TranscriptionWorker

  init() throws {
    fixture = try RecordingFixture()
    let clock = fixture.clock
    let changes = changes
    worker = TranscriptionWorker(
      segments: fixture.database.segments, talks: fixture.database.talks,
      sessions: fixture.database.sessions, store: fixture.store, transcriber: transcriber,
      now: { clock.current }, onChange: { change in changes.withLock { $0.append(change) } })
  }

  /// 1秒、2秒、3秒の区間を持つ講演。
  private func makeTalk() async throws -> Talk {
    let writer = try fixture.store.create(at: fixture.clock.current)
    _ = await writer.append(Sound.voice(6))
    let session = try await fixture.database.sessions.create(
      startedAt: fixture.clock.current, microphone: "m", audioFile: writer.name)
    let talk = try await fixture.database.talks.create(
      sessionID: session.id, name: "", language: .korean, start: .zero,
      startedAt: fixture.clock.current)
    for (start, end) in [(0.0, 1.0), (1, 3), (3, 6)] {
      let range = try #require(
        AudioRange(start: .init(seconds: start), end: .init(seconds: end)))
      _ = try await fixture.database.segments.append(
        talkID: talk.id, range: range, startedAt: fixture.clock.current)
    }
    return talk
  }

  private func segments(_ talk: Talk) async throws -> [Segment] {
    try await fixture.database.segments.all(talkID: talk.id)
  }

  @Test("古い順に1つずつ、正しい区間の音を講演の言語で文字にする")
  func order() async throws {
    let talk = try await makeTalk()
    await worker.processAll()
    #expect(try await segments(talk).map(\.text) == ["1秒", "2秒", "3秒"])
    #expect(transcriber.languages.current == [.korean, .korean, .korean])
    #expect(try await fixture.database.segments.countUnfinished() == 0)
  }

  @Test("失敗した区間は部品を読み込み直して後でやり直し、その間もほかの区間は進む")
  func retry() async throws {
    let talk = try await makeTalk()
    transcriber.failures.withLock { $0 = [TranscriberError.failed("x")] }
    await worker.processAll()
    #expect(try await segments(talk).map(\.text) == [nil, "2秒", "3秒"])
    #expect(
      try await fixture.database.segments.progress()
        == [.init(talkID: talk.id, kind: .transcription, done: 2, total: 3)])
    #expect(try await segments(talk).first?.status == .pending)
    #expect(transcriber.unloadCount.current == 1)

    fixture.clock.withLock { $0 += 29 }
    await worker.processAll()
    #expect(try await segments(talk).first?.text == nil)
    fixture.clock.withLock { $0 += 1 }
    await worker.processAll()
    #expect(try await segments(talk).first?.text == "1秒")
  }

  @Test("決めた回数だけ失敗したら手動に回り、手動でやり直せる")
  func givesUp() async throws {
    let talk = try await makeTalk()
    await worker.setSuspended(true)
    await worker.processAll()
    #expect(try await fixture.database.segments.countUnfinished() == 3)
    await worker.setSuspended(false)
    // 1つ目だけが失敗し続ける
    transcriber.failures.withLock { $0 = [TranscriberError.failed("x")] }
    await worker.processAll()
    for delay in [30.0, 120, 600] {
      transcriber.failures.withLock { $0 = [TranscriberError.failed("x")] }
      fixture.clock.withLock { $0 += delay }
      await worker.processAll()
    }
    #expect(try await segments(talk).map(\.status) == [.failed, .done, .done])
    #expect(try await segments(talk).first?.failureCount == 4)
    fixture.clock.withLock { $0 += 10_000 }
    await worker.processAll()
    #expect(try await segments(talk).first?.status == .failed)

    try await fixture.database.segments.retryFailed(talkID: talk.id)
    await worker.processAll()
    #expect(try await segments(talk).first?.text == "1秒")
  }

  @Test("モデルが無い間は失敗に数えず、使えるようになったらすべて処理する")
  func unavailable() async throws {
    let talk = try await makeTalk()
    transcriber.failures.withLock { $0 = [TranscriberError.unavailable("モデルなし")] }
    await worker.processAll()
    #expect(try await segments(talk).map(\.failureCount) == [0, 0, 0])
    #expect(try await segments(talk).map(\.status) == [.pending, .pending, .pending])
    #expect(changes.current == [.unavailable(true)])
    await worker.processAll()
    #expect(try await segments(talk).map(\.text) == ["1秒", "2秒", "3秒"])
    #expect(changes.current.contains(.unavailable(false)))
  }
}

@Test("やり直しは30秒後、2分後、10分後で、その後は手動")
func retryDelays() {
  #expect((0...5).map(RetryPolicy.delay) == [nil, 30, 120, 600, nil, nil])
}
