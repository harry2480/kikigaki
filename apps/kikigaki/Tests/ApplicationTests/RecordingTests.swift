import Domain
import Foundation
import Infrastructure
import TestSupport
import Testing

@testable import Application

/// 実際のWAVとSQLiteを使い、マイクだけを差し替えた録音。
struct RecordingFixture {
  let directory: TemporaryDirectory
  let database: AppDatabase
  let store: WAVFileStore
  let capture = FakeCapture()
  let sleep = FakeSleepPreventer()
  /// 音の長さに合わせて進む時計。
  let clock = Locked(Date(timeIntervalSince1970: 1_800_000_000))
  let recorder: Recorder

  init(store override: (any AudioFileStore)? = nil) throws {
    directory = try TemporaryDirectory()
    database = try AppDatabase(path: directory.path("data.sqlite"))
    store = try WAVFileStore(directory: directory.url.appendingPathComponent("audio"))
    let clock = clock
    recorder = Recorder(
      capture: capture, store: override ?? store, sleepPreventer: sleep, now: { clock.current })
  }

  var repositories: RecordLedger.Repositories {
    .init(
      sessions: database.sessions, talks: database.talks,
      segments: database.segments, pauses: database.pauses)
  }

  /// 0.1秒ずつ音を流し、録音に取り込まれるまで待つ。
  func play(_ samples: [Int16]) async {
    let isRecording = await recorder.snapshot().state == .recording
    var expected = await recorder.snapshot().length.frames
    for start in stride(from: 0, to: samples.count, by: 1_600) {
      let chunk = Array(samples[start..<min(start + 1_600, samples.count)])
      clock.withLock { $0 += Double(chunk.count) / 16_000 }
      capture.send(.samples(chunk))
      if isRecording {
        expected += Int64(chunk.count)
        let target = expected
        _ = await eventually { await recorder.snapshot().length.frames >= target }
      }
    }
  }

  func start(_ name: String = "講演") async throws {
    try await recorder.start(
      talk: .init(name: name, language: .english), source: FakeCapture.builtIn)
  }

  func recovery() -> RecordingRecovery {
    .init(
      store: store, repositories: repositories, interruptedWork: database.interruptedWork,
      makeDetector: { throw CaptureError.failed("モデルなし") })
  }
}

struct BrokenDetector: SpeechDetector {
  func hasSpeech(_ samples: [Int16]) async throws -> Bool { throw CaptureError.failed("壊れた") }
}

@Suite("録音")
struct RecordingTests {
  @Test("録音した音がWAVに残り、眠りの防止は録音中だけ働く")
  func recordsToFile() async throws {
    let fixture = try RecordingFixture()
    try await fixture.start()
    #expect(fixture.sleep.isActive.current)
    let voice = Sound.voice(1)
    await fixture.play(voice)
    try await fixture.recorder.stop()
    #expect(!fixture.sleep.isActive.current)

    let file = try #require(try fixture.store.repairAll().first)
    #expect(file.length.seconds == 1)
    let range = try #require(AudioRange(start: .zero, end: file.length))
    #expect(try fixture.store.read(file.name, range: range) == voice)
    let data = try Data(
      contentsOf: fixture.directory.url.appendingPathComponent("audio/\(file.name)"))
    #expect(data.prefix(44) == WAVHeader.make(dataBytes: 32_000))
  }

  @Test("配信の最初からの録音は、届く速さが落ち着くと追いついたとみなす")
  func catchesUp() async throws {
    let fixture = try RecordingFixture()
    let broadcastStart = fixture.clock.current.addingTimeInterval(-600)
    try await fixture.recorder.start(
      talk: .init(name: "配信", language: .english), source: FakeCapture.builtIn,
      broadcastStart: broadcastStart)
    /// `elapsed` 秒の間に、`seconds` 秒分の音が届いた。
    func receive(_ seconds: Double, elapsed: Double) async {
      let length = await fixture.recorder.snapshot().length.seconds
      fixture.clock.withLock { $0 += elapsed }
      fixture.capture.send(.samples(Sound.silence(seconds)))
      _ = await eventually {
        await fixture.recorder.snapshot().length.seconds >= length + seconds
      }
    }
    await receive(5, elapsed: 5)
    await receive(100, elapsed: 10)
    var snapshot = await fixture.recorder.snapshot()
    #expect(snapshot.isCatchingUp)
    #expect(snapshot.broadcastTime == broadcastStart.addingTimeInterval(105))
    await receive(10, elapsed: 10)
    snapshot = await fixture.recorder.snapshot()
    #expect(!snapshot.isCatchingUp)
    // 切れてつなぎ直す間は、追いついていないことにしない
    fixture.capture.send(.unavailable)
    await receive(40, elapsed: 30)
    snapshot = await fixture.recorder.snapshot()
    #expect(!snapshot.isCatchingUp)
    try await fixture.recorder.stop()
  }

  @Test("一時停止中の音は保存されず、後ろにも渡らない")
  func pause() async throws {
    let fixture = try RecordingFixture()
    try await fixture.start()
    await fixture.play(Sound.voice(1))
    try await fixture.recorder.pause()
    await fixture.play(Sound.voice(5))
    try await fixture.recorder.stop()
    let file = try #require(try fixture.store.repairAll().first)
    #expect(file.length.seconds == 1)
    var seconds = 0.0
    var positions: [Double] = []
    for await event in fixture.recorder.events {
      if case .audio(let samples, _, _) = event { seconds += Double(samples.count) / 16_000 }
      if case .paused(let position, _) = event { positions.append(position.seconds) }
      if case .stopped = event { break }
    }
    #expect(abs(seconds - 1) < 0.001)
    #expect(positions == [1])
  }

  @Test("許されない操作は拒否され、状態は変わらない")
  func rejects() async throws {
    let fixture = try RecordingFixture()
    await #expect(throws: RecorderError.notAllowed(.pause, .stopped)) {
      try await fixture.recorder.pause()
    }
    await #expect(throws: RecorderError.notAllowed(.stop, .stopped)) {
      try await fixture.recorder.stop()
    }
    try await fixture.start()
    await #expect(throws: RecorderError.notAllowed(.start, .recording)) {
      try await fixture.start()
    }
    #expect(await fixture.recorder.snapshot().state == .recording)
    try await fixture.recorder.stop()
  }

  @Test("マイクを使えなければ録音中にならず、ファイルも残らない")
  func captureFailure() async throws {
    let fixture = try RecordingFixture()
    fixture.capture.error.withLock { $0 = .permissionDenied }
    await #expect(throws: CaptureError.permissionDenied) { try await fixture.start() }
    #expect(await fixture.recorder.snapshot().state == .stopped)
    #expect(!fixture.sleep.isActive.current)
    #expect(try fixture.store.repairAll().isEmpty)
  }

  @Test("後ろの処理が誰も受け取らなくても、録音は続く")
  func independentOfConsumers() async throws {
    let fixture = try RecordingFixture()
    try await fixture.start()
    await fixture.play(Sound.voice(20))
    try await fixture.recorder.stop()
    #expect(try fixture.store.repairAll().first?.length.seconds == 20)
  }

  @Test("DBが書けない間も録音は続き、戻ったら欠けも重複もなく記録される")
  func databaseFailure() async throws {
    let fixture = try RecordingFixture()
    let failing = FlakySessions(base: fixture.database.sessions)
    let changes = Locked<[RecordLedger.Change]>([])
    let ledger = RecordLedger(
      repositories: .init(
        sessions: failing, talks: fixture.database.talks,
        segments: fixture.database.segments, pauses: fixture.database.pauses),
      sleep: { _ in try? await Task.sleep(for: .milliseconds(5)) },
      onChange: { change in changes.withLock { $0.append(change) } })
    // 声を調べる部品も壊れている
    let pipeline = SegmentPipeline(ledger: ledger, makeDetector: { BrokenDetector() })
    let events = fixture.recorder.events
    let task = Task { await pipeline.run(events) }

    try await fixture.start()
    await fixture.play(Sound.voice(6) + Sound.silence(1) + Sound.voice(2))
    try await fixture.recorder.stop()
    #expect(try fixture.store.repairAll().first?.length.seconds == 9)
    #expect(try await fixture.database.sessions.all().isEmpty)

    failing.isBroken.withLock { $0 = false }
    #expect(
      await eventually {
        changes.current.contains { if case .sessionEnded = $0 { true } else { false } }
      })
    #expect(changes.current.prefix(2) == [.failing(true), .failing(false)])
    let talk = try #require(try await fixture.database.talks.all().first)
    #expect(talk.end?.seconds == 9)
    let segments = try await fixture.database.segments.all(talkID: talk.id)
    #expect(segments.count == 2)
    #expect(segments.last?.range.end.seconds == 9)
    task.cancel()
  }

  @Test("次の講演で区切っても音は途切れず、2つの講演に分かれる")
  func nextTalk() async throws {
    let fixture = try RecordingFixture()
    let ledger = RecordLedger(repositories: fixture.repositories)
    let pipeline = SegmentPipeline(ledger: ledger, makeDetector: { BrokenDetector() })
    let events = fixture.recorder.events
    let task = Task { await pipeline.run(events) }
    try await fixture.start("1本目")
    await fixture.play(Sound.voice(3))
    try await fixture.recorder.next(talk: .init(name: " 2本目 ", language: .japanese))
    await fixture.play(Sound.voice(2))
    try await fixture.recorder.pause()
    fixture.clock.withLock { $0 += 600 }
    try await fixture.recorder.resume()
    await fixture.play(Sound.voice(6))
    try await fixture.recorder.stop()

    #expect(
      try await eventually { try await fixture.database.sessions.all().first?.endedAt != nil })
    let talks = try await fixture.database.talks.all()
    #expect(talks.map(\.name) == ["2本目", "1本目"])
    #expect(talks.map(\.language) == [.japanese, .english])
    #expect(talks[1].end == talks[0].start)
    #expect(talks[0].start.seconds == 3)
    #expect(talks.map(\.noteStatus) == [.pending, .pending])
    #expect(try fixture.store.repairAll().first?.length.seconds == 11)

    let first = try await fixture.database.segments.all(talkID: talks[1].id)
    #expect(first.map(\.range.end.seconds) == [3])
    let pauses = try await fixture.database.pauses.all(sessionID: talks[0].sessionID)
    #expect(pauses.map(\.position.seconds) == [5])
    #expect(pauses.first?.resumedAt?.timeIntervalSince(pauses[0].pausedAt) == 600)
    task.cancel()
  }

  @Test("名前を入れる間に録音が進んでも、押した時刻で講演が分かれる")
  func nextTalkAtMark() async throws {
    let fixture = try RecordingFixture()
    let ledger = RecordLedger(repositories: fixture.repositories)
    let pipeline = SegmentPipeline(ledger: ledger, makeDetector: { BrokenDetector() })
    let events = fixture.recorder.events
    let task = Task { await pipeline.run(events) }
    try await fixture.start("1本目")
    await fixture.play(Sound.voice(3))
    let position = try await fixture.recorder.mark()
    let markedAt = fixture.clock.current
    // 押した後に区切れた区間も、次の講演に入る
    await fixture.play(Sound.voice(6) + Sound.silence(1) + Sound.voice(2))
    try await fixture.recorder.next(talk: .init(name: "2本目", language: .japanese), at: position)
    try await fixture.recorder.stop()

    #expect(
      try await eventually { try await fixture.database.sessions.all().first?.endedAt != nil })
    let talks = try await fixture.database.talks.all()
    #expect(talks.map(\.name) == ["2本目", "1本目"])
    #expect(talks[0].start.seconds == 3)
    #expect(talks[1].end?.seconds == 3)
    #expect(abs(talks[0].startedAt.timeIntervalSince(markedAt)) < 0.01)
    let first = try await fixture.database.segments.all(talkID: talks[1].id)
    #expect(first.map(\.range.end.seconds) == [3])
    let second = try await fixture.database.segments.all(talkID: talks[0].id)
    #expect(second.count == 2)
    #expect(second.first?.range.start.seconds == 3)
    #expect(second.last?.range.end.seconds == 12)
    #expect(try fixture.store.repairAll().first?.length.seconds == 12)
    task.cancel()
  }

  @Test("区切らずに戻ると、待たせていた区間は今の講演に入る")
  func unmark() async throws {
    let fixture = try RecordingFixture()
    let ledger = RecordLedger(repositories: fixture.repositories)
    let pipeline = SegmentPipeline(ledger: ledger, makeDetector: { BrokenDetector() })
    let events = fixture.recorder.events
    let task = Task { await pipeline.run(events) }
    try await fixture.start()
    await fixture.play(Sound.voice(3))
    let position = try await fixture.recorder.mark()
    await fixture.play(Sound.voice(6) + Sound.silence(1))
    await fixture.recorder.unmark(position)
    // 取り消した位置では、もう区切れない
    await #expect(throws: RecorderError.markNotFound) {
      try await fixture.recorder.next(talk: .init(name: "", language: .auto), at: position)
    }
    let talk = try await fixture.database.talks.all().first
    #expect(
      try await eventually {
        guard let talk else { return false }
        return try await fixture.database.segments.all(talkID: talk.id).count == 2
      })
    #expect(try await fixture.database.talks.all().count == 1)
    try await fixture.recorder.stop()
    task.cancel()
  }

  @Test("名前を入れる画面を閉じ忘れても、区間は記録に回る")
  func markExpires() async throws {
    let fixture = try RecordingFixture()
    try await fixture.start()
    await fixture.play(Sound.voice(1))
    let position = try await fixture.recorder.mark()
    fixture.capture.send(
      .samples(Sound.silence(Recorder.markLifetime + 1)))
    _ = await eventually {
      await fixture.recorder.snapshot().length.seconds > Recorder.markLifetime
    }
    await #expect(throws: RecorderError.markNotFound) {
      try await fixture.recorder.next(talk: .init(name: "", language: .auto), at: position)
    }
    #expect(await fixture.recorder.snapshot().state == .recording)
    try await fixture.recorder.stop()
  }
}

/// 直るまで失敗し続けるDB。
struct FlakySessions: SessionRepository {
  let base: any SessionRepository
  let isBroken = Locked(true)

  init(base: any SessionRepository) { self.base = base }

  func create(
    startedAt: Date, microphone: String, audioFile: String, broadcast: VideoLink?
  ) async throws -> Session {
    if isBroken.current { throw CaptureError.failed("DB") }
    return try await base.create(
      startedAt: startedAt, microphone: microphone, audioFile: audioFile, broadcast: broadcast)
  }
  func end(_ id: Session.ID, at date: Date) async throws { try await base.end(id, at: date) }
  func find(_ id: Session.ID) async throws -> Session? { try await base.find(id) }
  func all() async throws -> [Session] { try await base.all() }
}

@Suite("音量と無音")
struct LevelTests {
  @Test("録音の前に音量を測れ、使わなくなると取り込みを止める")
  func monitor() async throws {
    let capture = FakeCapture()
    let monitor = SourceMonitor(capture: capture, idleSeconds: 0.3)
    #expect(try await monitor.check(FakeCapture.builtIn) == SoundLevel.floor)
    capture.send(.samples(Sound.voice(0.1)))
    #expect(try await eventually { try await monitor.check(FakeCapture.builtIn) > -20 })
    #expect(capture.startCount.current == 1)
    #expect(await eventually { capture.stopCount.current == 1 })
  }

  @Test("無音が1分続くと警告し、一時停止中は数えず、音が戻ると消える")
  func silence() async throws {
    let fixture = try RecordingFixture()
    let pipeline = SegmentPipeline(
      ledger: RecordLedger(repositories: fixture.repositories),
      makeDetector: { BrokenDetector() })
    let date = Date(timeIntervalSince1970: 0)
    await pipeline.handle(
      .started(
        talk: .init(name: "", language: .auto), microphone: "m", audioFile: "a.wav", at: date))
    await pipeline.handle(.audio(Sound.silence(59), position: .zero, at: date))
    #expect(await !pipeline.isSilenceWarning)
    await pipeline.handle(.paused(position: .init(seconds: 59), at: date))
    await pipeline.handle(.resumed(at: date.addingTimeInterval(600)))
    #expect(await !pipeline.isSilenceWarning)
    await pipeline.handle(
      .audio(
        Sound.silence(1.1), position: .init(seconds: 59), at: date.addingTimeInterval(600)))
    #expect(await pipeline.isSilenceWarning)
    await pipeline.handle(
      .audio(
        Sound.voice(0.1), position: .init(seconds: 60.1), at: date.addingTimeInterval(601.1)))
    #expect(await !pipeline.isSilenceWarning)
  }

  @Test("マイクが外れて切り替わっても録音が続き、警告が分かる")
  func switched() async throws {
    let fixture = try RecordingFixture()
    try await fixture.recorder.start(
      talk: .init(name: "", language: .auto), source: FakeCapture.external)
    await fixture.play(Sound.voice(1))
    fixture.capture.send(.unavailable)
    #expect(await eventually { await fixture.recorder.snapshot().isSourceUnavailable })
    fixture.capture.send(.switched(to: FakeCapture.builtIn))
    await fixture.play(Sound.voice(1))
    let snapshot = await fixture.recorder.snapshot()
    #expect(snapshot.state == .recording)
    #expect(snapshot.isSourceSwitched)
    #expect(!snapshot.isSourceUnavailable)
    #expect(snapshot.source == FakeCapture.builtIn)
    #expect(snapshot.length.seconds == 2)
    try await fixture.recorder.stop()
  }
}

@Suite("落ちた後の復旧")
struct RecoveryTests {
  /// 録音中に落ちたのと同じ状態を作る。最初の区間だけが記録されている。
  private func crash(_ fixture: RecordingFixture, inDatabase: Bool = true) async throws {
    let writer = try fixture.store.create(at: fixture.clock.current)
    _ = await writer.append(Sound.voice(6) + Sound.silence(1) + Sound.voice(4))
    guard inDatabase else { return }
    let session = try await fixture.database.sessions.create(
      startedAt: fixture.clock.current, microphone: "内蔵", audioFile: writer.name)
    let talk = try await fixture.database.talks.create(
      sessionID: session.id, name: "途中の講演", language: .english, start: .zero,
      startedAt: fixture.clock.current)
    let range = try #require(AudioRange(start: .zero, end: .init(seconds: 6.8)))
    _ = try await fixture.database.segments.append(
      talkID: talk.id, range: range, startedAt: fixture.clock.current)
    _ = try await fixture.database.segments.claimNext()
  }

  @Test("長さの欄が直り、区切り残した音も順番待ちに入る。もう一度行っても増えない")
  func recovers() async throws {
    let fixture = try RecordingFixture()
    try await crash(fixture)
    for _ in 0..<2 {
      try await fixture.recovery().run()
      let talk = try #require(try await fixture.database.talks.all().first)
      #expect(talk.end?.seconds == 11)
      #expect(talk.noteStatus == .pending)
      let segments = try await fixture.database.segments.all(talkID: talk.id)
      #expect(segments.map(\.status) == [.pending, .pending])
      #expect(segments.last?.range.end.seconds == 11)
      #expect(try await fixture.database.sessions.all().map { $0.endedAt != nil } == [true])
    }
    let file = try #require(try fixture.store.repairAll().first)
    let data = try Data(
      contentsOf: fixture.directory.url.appendingPathComponent("audio/\(file.name)"))
    #expect(data.prefix(44) == WAVHeader.make(dataBytes: data.count - 44))
    #expect(await fixture.recorder.snapshot().state == .stopped)
  }

  @Test("DBに記録が無い音声も、講演として読めるようにする")
  func orphan() async throws {
    let fixture = try RecordingFixture()
    try await crash(fixture, inDatabase: false)
    try await fixture.recovery().run()
    try await fixture.recovery().run()
    let talks = try await fixture.database.talks.all()
    #expect(talks.count == 1)
    let segments = try await fixture.database.segments.all(talkID: talks[0].id)
    #expect(segments.count == 2)
    #expect(segments.last?.range.end.seconds == 11)
  }

  @Test("途中で切れた標本があっても、音のデータは変えない")
  func oddBytes() async throws {
    let fixture = try RecordingFixture()
    let url = fixture.directory.url.appendingPathComponent("audio/x.wav")
    let sound = Data([1, 2, 3, 4, 5])
    try (WAVHeader.make(dataBytes: 0) + sound).write(to: url)
    #expect(try fixture.store.repairAll().first?.length.frames == 2)
    let data = try Data(contentsOf: url)
    #expect(data.dropFirst(44) == sound)
    #expect(data[40..<44] == WAVHeader.littleEndian(4))
  }

  @Test("同じ秒に始めた録音は、前の音声を上書きしない")
  func sameSecond() async throws {
    let fixture = try RecordingFixture()
    let first = try fixture.store.create(at: fixture.clock.current)
    _ = await first.append(Sound.voice(1))
    let second = try fixture.store.create(at: fixture.clock.current)
    #expect(first.name != second.name)
    #expect(try fixture.store.repairAll().map(\.length.seconds).sorted() == [0, 1])
  }
}
