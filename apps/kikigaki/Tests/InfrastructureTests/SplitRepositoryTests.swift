import Foundation
import GRDB
import TestSupport
import Testing

@testable import Domain
@testable import Infrastructure

@Suite("分けた文の保存")
struct SplitRepositoryTests {
  private let directory: TemporaryDirectory
  private let database: AppDatabase
  private let date = Date(timeIntervalSince1970: 1_800_000_000)

  init() throws {
    directory = try TemporaryDirectory()
    database = try AppDatabase(path: directory.path("data.sqlite"))
  }

  /// 10秒の文が並び、話者を1人付けた講演。
  private func makeTalk(_ texts: [String], hasManyTalks: Bool = false) async throws -> [Segment] {
    let session = try await database.sessions.create(
      startedAt: date, microphone: "m", audioFile: UUID().uuidString)
    let ranges = try texts.indices.map { index in
      let start = Double(index * 10)
      let range = AudioRange(start: .init(seconds: start), end: .init(seconds: start + 10))
      return (range: try #require(range), startedAt: date.addingTimeInterval(start))
    }
    let talk = try await database.talks.add(
      sessionID: session.id, name: "講演", language: .english, start: .zero,
      end: .init(seconds: Double(texts.count * 10)), startedAt: date, segments: ranges,
      hasManyTalks: hasManyTalks)
    for (segment, text) in zip(try await database.segments.all(talkID: talk.id), texts) {
      try await database.segments.complete(segment.id, text: text)
    }
    _ = try await database.speakers.claimNext()
    let segments = try await database.segments.all(talkID: talk.id)
    try await database.speakers.complete(
      talkID: talk.id, numbers: Dictionary(uniqueKeysWithValues: segments.map { ($0.id, 1) }))
    try await database.translations.enqueueMissing(isNeeded: TranslationRules.isNeeded)
    return try await database.segments.all(talkID: talk.id)
  }

  private func cut(
    _ segment: Segment, _ first: String, at seconds: Double
  ) async throws -> (first: Segment, second: Segment) {
    try await database.segments.cut(
      segment.id, first: first, base: segment.currentText ?? "", at: .init(seconds: seconds),
      isTranslationNeeded: TranslationRules.isNeeded)
  }

  private func join(_ id: Segment.ID) async throws -> Segment {
    try await database.segments.joinToPrevious(
      id, isTranslationNeeded: TranslationRules.isNeeded)
  }

  private func translation(_ id: Segment.ID) async throws -> Translation {
    try #require(try await database.translations.find(segmentIDs: [id]).first)
  }

  @Test("原文の列を変えずに分け、つなぐと元の文とまったく同じに戻る")
  func cutsAndJoins() async throws {
    let segments = try await makeTalk(["Please welcome her. Hello all.", "Next."])
    let (first, second) = try await cut(segments[0], "Please welcome her.", at: 6)
    #expect(first.currentText == "Please welcome her." && second.currentText == "Hello all.")
    #expect(first.text == segments[0].text && second.text == segments[0].text)
    #expect(first.range.end.seconds == 6 && second.range.start.seconds == 6)
    #expect(second.range.end == segments[0].range.end)
    #expect(second.startedAt == date.addingTimeInterval(6) && second.speaker == 1)
    #expect(
      try await database.segments.all(talkID: 1).map(\.id)
        == [first.id, second.id, segments[1].id])
    #expect(try await database.talks.find(1)?.isEditedSinceNote == true)

    let moved = try await database.segments.moveStart(of: second.id, to: .init(seconds: 4.5))
    #expect(moved.first.range.end.seconds == 4.5 && moved.second.range.start.seconds == 4.5)
    #expect(moved.second.startedAt == date.addingTimeInterval(4.5))

    // 2回分けても、後ろから順に戻せる
    let (_, third) = try await cut(moved.second, "Hello", at: 7)
    #expect(third.currentText == "all." && third.wholeStart == .zero)
    #expect(try await join(third.id).currentText == "Hello all.")
    #expect(try await join(second.id) == segments[0])
    #expect(try await database.segments.all(talkID: 1) == segments)
    #expect(try await translation(segments[0].id).status == .pending)
    #expect(try await database.translations.find(segmentIDs: [second.id, third.id]).isEmpty)
  }

  @Test("分けた両方の訳を作り直し、前の文の流れは音声の順に渡す")
  func translates() async throws {
    let segments = try await makeTalk(["One. Two.", "Three."])
    _ = try await database.translations.begin(
      try await database.translations.pending(excluding: [], limit: 10))
    try await database.translations.complete(
      [segments[0].id: "一。二。", segments[1].id: "三。"], model: "m")
    let (first, second) = try await cut(segments[0], "One.", at: 5)
    #expect(try await translation(first.id).text == nil)
    #expect(
      try await database.translations.pending(excluding: [], limit: 10).map(\.text)
        == ["One.", "Two."])
    // 後から加えた文でも、音声で後ろにある文の訳は渡さない
    #expect(try await database.translations.previous(before: second.id, limit: 5).isEmpty)
    #expect(
      try await database.translations.previous(before: first.id, limit: 5).isEmpty)
  }

  @Test("怪しい所は語句のある側に付き、つなぐと戻る")
  func doubts() async throws {
    let segment = try await makeTalk(["clawed here. gaga there."])[0]
    _ = try await database.doubts.claimNext(excluding: [])
    _ = try await database.doubts.complete(
      talkID: 1,
      doubts: ["clawed", "gaga", "here"].map {
        .init(segmentID: segment.id, phrase: $0, candidates: ["x"], reason: "")
      })
    let (first, second) = try await cut(segment, "clawed here.", at: 5)
    func phrases(_ id: Segment.ID) async throws -> Set<String> {
      Set(try await database.doubts.find(segmentIDs: [id]).map(\.content.phrase))
    }
    // 「here」は「there」の中にもある
    #expect(try await phrases(first.id) == ["clawed", "here"])
    #expect(try await phrases(second.id) == ["gaga", "here"])
    _ = try await join(second.id)
    #expect(try await phrases(first.id) == ["clawed", "gaga", "here"])
    #expect(try await database.doubts.all(talkID: 1).count == 3)
  }

  @Test("自動で直した所は、分けた後でも戻せる")
  func undoesFixes() async throws {
    let segment = try await makeTalk(["Hello all. clawed code here."])[0]
    _ = try await database.doubts.claimNext(excluding: [])
    _ = try await database.doubts.complete(
      talkID: 1,
      doubts: [
        .init(
          segmentID: segment.id, phrase: "clawed code", candidates: ["Claude Code"], reason: "")
      ], sure: ["clawed code"], isTranslationNeeded: TranslationRules.isNeeded)
    let fixed = try #require(try await database.segments.find([segment.id]).first)
    let (first, second) = try await cut(fixed, "Hello all.", at: 3)
    #expect(first.editedText == nil && second.currentText == "Claude Code here.")
    let doubt = try #require(try await database.doubts.find(segmentIDs: [second.id]).first)
    let undone = try await database.doubts.undoFixes(
      [doubt.id], talkID: 1, isTranslationNeeded: TranslationRules.isNeeded)
    #expect(undone.changed == [second.id])
    #expect(
      try await database.segments.find([second.id]).first?.currentText == "clawed code here.")
  }

  @Test("分けた文は別々に直せ、機械の文に戻しても、受け持つ所だけになる")
  func edits() async throws {
    let segment = try await makeTalk(["One. Two."])[0]
    let (first, second) = try await cut(segment, "One.", at: 5)
    func edit(_ id: Segment.ID, _ text: String?, _ base: String) async throws -> Segment {
      try await database.segments.edit(
        id, text: text, base: base, isTranslationNeeded: TranslationRules.isNeeded)
    }
    #expect(try await edit(second.id, "2", "Two.").currentText == "2")
    #expect(try await edit(second.id, nil, "2").currentText == "Two.")
    _ = try await edit(first.id, "1", "One.")
    let joined = try await join(second.id)
    #expect(joined.currentText == "1 Two." && joined.partText == nil)
    #expect(try await edit(first.id, nil, "1 Two.").currentText == "One. Two.")
  }

  @Test("合わない文、ほかで直された文、別の文との間、判定の途中では変えない")
  func rejects() async throws {
    let segments = try await makeTalk(["One. Two.", "Three. Four."])
    await #expect(throws: RepositoryError.editedElsewhere) {
      _ = try await database.segments.cut(
        segments[0].id, first: "One.", base: "old", at: .init(seconds: 5),
        isTranslationNeeded: TranslationRules.isNeeded)
    }
    await #expect(throws: RepositoryError.notAllowed) {
      _ = try await cut(segments[0], "One. Two.", at: 5)
    }
    let (_, second) = try await cut(segments[1], "Three.", at: 15)
    for id in [segments[0].id, segments[1].id] {
      await #expect(throws: RepositoryError.notAllowed) { _ = try await join(id) }
      await #expect(throws: RepositoryError.notAllowed) {
        _ = try await database.segments.moveStart(of: id, to: .init(seconds: 12))
      }
    }
    try await database.writer.write { db in
      try db.execute(sql: "UPDATE talks SET speakerStatus = 'processing'")
    }
    await #expect(throws: RepositoryError.notAllowed) {
      _ = try await cut(segments[0], "One.", at: 5)
    }
    await #expect(throws: RepositoryError.notAllowed) { _ = try await join(second.id) }
  }

  @Test("講演の区切りは分けた文を含み、分けた講演にも引き継ぐ")
  func divides() async throws {
    let segments = try await makeTalk(["One. Two.", "Three. Four."], hasManyTalks: true)
    _ = try await database.divisions.claimNext(excluding: [])
    try await database.divisions.complete(
      talkID: 1,
      parts: [
        .init(first: segments[0].id, last: segments[0].id, name: "a"),
        .init(first: segments[1].id, last: segments[1].id, name: "b"),
      ])
    let (first, second) = try await cut(segments[0], "One.", at: 5)
    let parts = try await database.divisions.parts(talkID: 1)
    #expect(parts[0].first == first.id && parts[0].last == second.id)
    let made = try await database.divisions.apply(talkID: 1, parts: parts)
    let copied = try await database.segments.all(talkID: made[0].id)
    #expect(copied.map(\.currentText) == ["One.", "Two."])
    #expect(try await join(copied[1].id).text == "One. Two.")
    // 分けた後の元の録音は変えない
    await #expect(throws: RepositoryError.notAllowed) { _ = try await join(second.id) }
  }

  @Test("文の話者を、今いる話者か新しい話者に替える")
  func assigns() async throws {
    let segments = try await makeTalk(["a", "b", "c"])
    let ids = segments.map(\.id)
    try await database.speakers.assign(.named("司会"), to: [ids[1]], talkID: 1)
    #expect(try await database.segments.all(talkID: 1).map(\.speaker) == [1, 2, 1])
    try await database.speakers.assign(.named("司会"), to: [ids[2]], talkID: 1)
    try await database.speakers.assign(.known(1), to: [ids[1]], talkID: 1)
    #expect(try await database.segments.all(talkID: 1).map(\.speaker) == [1, 1, 2])
    #expect(
      try await database.speakers.all(talkID: 1)
        == [.init(number: 1, name: ""), .init(number: 2, name: "司会")])
    #expect(try await database.talks.find(1)?.isEditedSinceNote == true)

    // 1つでも合わなければ、新しい話者も加えない
    await #expect(throws: RepositoryError.notFound) {
      try await database.speakers.assign(.known(9), to: [ids[0]], talkID: 1)
    }
    await #expect(throws: RepositoryError.notFound) {
      try await database.speakers.assign(.named("新"), to: [ids[0], 999], talkID: 1)
    }
    #expect(try await database.segments.all(talkID: 1).map(\.speaker) == [1, 1, 2])
    #expect(try await database.speakers.all(talkID: 1).count == 2)
  }
}
