import Domain
import Foundation
import TestSupport
import Testing

@testable import Application

@Suite("書きかけの文")
struct DraftTests {
  /// 録音の流れを、書きかけの文を作る所までつなぐ。
  private struct Fixture {
    let recording: RecordingFixture
    let transcriber = TestSupport.FakeTranscriber(sentences: [
      "one two three four five six seven eight"
    ])
    let talkID = Locked<Talk.ID?>(nil)
    let drafts = Locked<[TranscriptDraft]>([])
    let pipeline: SegmentPipeline
    let worker: DraftWorker

    init() throws {
      recording = try RecordingFixture()
      let (talkID, drafts, database) = (talkID, drafts, recording.database)
      let ledger = RecordLedger(
        repositories: recording.repositories,
        onChange: { change in
          if case .talkStarted(let id) = change { talkID.withLock { $0 = id } }
        })
      pipeline = SegmentPipeline(ledger: ledger, makeDetector: { BrokenDetector() })
      worker = DraftWorker(
        pipeline: pipeline,
        transcription: TranscriptionWorker(
          segments: database.segments, talks: database.talks, sessions: database.sessions,
          store: recording.store, transcriber: transcriber),
        transcriber: transcriber, talks: database.talks, currentTalkID: { talkID.current },
        onDraft: { draft in drafts.withLock { $0.append(draft) } })
    }

    func start() async {
      await pipeline.handle(
        .started(
          talk: .init(name: "", language: .auto), microphone: "m", audioFile: "a.wav",
          at: Date(timeIntervalSince1970: 0)))
      _ = await eventually { talkID.current != nil }
    }

    func play(_ samples: [Int16], at seconds: Double) async {
      await pipeline.handle(
        .audio(
          samples, position: .init(seconds: seconds),
          at: Date(timeIntervalSince1970: seconds + Double(samples.count) / 16_000)))
    }
  }

  @Test("話している途中から文が出て、続きが増え、同じ音声は繰り返さない")
  func grows() async throws {
    let fixture = try Fixture()
    await fixture.start()
    await fixture.play(Sound.silence(2) + Sound.voice(0.5), at: 0)
    try await fixture.worker.update()
    #expect(fixture.drafts.current.isEmpty)

    await fixture.play(Sound.voice(1), at: 2.5)
    try await fixture.worker.update()
    try await fixture.worker.update()
    #expect(fixture.drafts.current.count == 1)

    await fixture.play(Sound.voice(1), at: 3.5)
    try await fixture.worker.update()
    let drafts = fixture.drafts.current
    #expect(drafts.count == 2)
    #expect(drafts[1].text.hasPrefix(drafts[0].text))
    #expect(drafts[1].text.count > drafts[0].text.count)
    #expect(drafts[0].start == drafts[1].start)
    // 話し始めの少し前から
    #expect((1.6...2).contains(drafts[0].start.seconds))
  }

  @Test("区切った後は、残りの音声だけを文字にする")
  func afterCut() async throws {
    let fixture = try Fixture()
    await fixture.start()
    await fixture.play(Sound.voice(6) + Sound.silence(1), at: 0)
    #expect(await fixture.pipeline.openSpeech() == nil)
    await fixture.play(Sound.voice(2), at: 7)
    let open = try #require(await fixture.pipeline.openSpeech())
    #expect((6.6...7).contains(open.range.start.seconds))
    #expect(Int64(open.samples.count) == open.range.end.frames - open.range.start.frames)
  }

  @Test("30秒続いて途中で区切ったときも、音声と範囲がずれない")
  func afterLongCut() async throws {
    let fixture = try Fixture()
    await fixture.start()
    for index in 0..<33 { await fixture.play(Sound.voice(1), at: Double(index)) }
    let open = try #require(await fixture.pipeline.openSpeech())
    #expect(open.range.start.seconds > 20)
    #expect(Int64(open.samples.count) == open.range.end.frames - open.range.start.frames)
  }

  @Test("次の講演の名前を入れている間と、後回しにしている間は出さない")
  func hidden() async throws {
    let fixture = try Fixture()
    await fixture.start()
    await fixture.play(Sound.voice(2), at: 0)
    await fixture.worker.setSuspended(true)
    try await fixture.worker.update()
    #expect(fixture.transcriber.draftLengths.current.isEmpty)
    await fixture.worker.setSuspended(false)
    await fixture.pipeline.handle(.marked(position: .init(seconds: 2)))
    await fixture.play(Sound.voice(2), at: 2)
    try await fixture.worker.update()
    #expect(fixture.transcriber.draftLengths.current.isEmpty)
  }

  @Test("話し始める前に、講演ごとに1回だけモデルを読み込んでおく")
  func prepare() async throws {
    let fixture = try Fixture()
    try await fixture.worker.update()
    #expect(fixture.transcriber.prepareCount.current == 0)
    await fixture.start()
    try await fixture.worker.update()
    try await fixture.worker.update()
    #expect(fixture.transcriber.prepareCount.current == 1)
    #expect(fixture.transcriber.draftLengths.current.isEmpty)
  }

  @Test("時間がかかるほど間を空ける")
  func rest() {
    #expect(DraftWorker.rest(after: 0.1) == 0.3)
    #expect(DraftWorker.rest(after: 0.5) == 0.5)
    #expect(DraftWorker.rest(after: 5) == 3)
  }
}
