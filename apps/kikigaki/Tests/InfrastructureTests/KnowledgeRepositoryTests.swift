import Domain
import Foundation
import TestSupport
import Testing

@testable import Infrastructure

@Suite("用語、ノート、翻訳の記録")
struct KnowledgeRepositoryTests {
  private let directory: TemporaryDirectory
  private let database: AppDatabase
  private let date = Date(timeIntervalSince1970: 1_800_000_000)

  init() throws {
    directory = try TemporaryDirectory()
    database = try AppDatabase(path: directory.path("data.sqlite"))
  }

  /// 10秒の区間を `texts` の数だけ持つ、終わった講演。nilは文字になっていない区間。
  private func makeTalk(_ texts: [String?]) async throws -> (talk: Talk, segments: [Segment]) {
    let session = try await database.sessions.create(
      startedAt: date, microphone: "m", audioFile: UUID().uuidString)
    let talk = try await database.talks.create(
      sessionID: session.id, name: "講演", language: .english, start: .zero, startedAt: date)
    for (index, text) in texts.enumerated() {
      let start = Double(index * 10)
      let range = try #require(
        AudioRange(start: .init(seconds: start), end: .init(seconds: start + 10)))
      let segment = try await database.segments.append(
        talkID: talk.id, range: range, startedAt: date.addingTimeInterval(start))
      if let text { try await database.segments.complete(segment.id, text: text) }
    }
    try await database.talks.end(talk.id, at: .init(seconds: Double(texts.count * 10)))
    try await database.speakers.skipNext()
    try await database.doubts.skipNext()
    return (
      try #require(try await database.talks.find(talk.id)),
      try await database.segments.all(talkID: talk.id)
    )
  }

  @Test("用語を追加、変更、削除でき、開き直しても残る")
  func terms() async throws {
    let content = try #require(Term.Content(heard: "", written: " Claude ", note: ""))
    #expect(content.heard == "Claude")
    let term = try await database.terms.create(content)
    let changed = try #require(Term.Content(heard: "クロード", written: "Claude", note: "AI"))
    try await database.terms.update(term.id, changed)
    let reopened = try AppDatabase(path: directory.path("data.sqlite"))
    #expect(try await reopened.terms.all() == [Term(id: term.id, content: changed)])
    try await reopened.terms.delete(term.id)
    #expect(try await reopened.terms.all().isEmpty)
    await #expect(throws: RepositoryError.notFound) { try await reopened.terms.delete(term.id) }
  }

  @Test("文字起こしが残っている講演のノートは、まだ取り出さない")
  func notesWaitForTranscription() async throws {
    let (talk, segments) = try await makeTalk(["a", nil])
    #expect(try await database.notes.claimNext(excluding: []) == nil)
    try await database.segments.complete(segments[1].id, text: "b")
    try await database.speakers.skipNext()
    try await database.doubts.skipNext()
    #expect(try await database.notes.claimNext(excluding: [talk.id]) == nil)
    #expect(try await database.notes.claimNext(excluding: [])?.id == talk.id)
    #expect(try await database.notes.claimNext(excluding: []) == nil)
  }

  @Test("作っている途中のノートは、作り直しも分割もできない")
  func processingIsProtected() async throws {
    let (talk, segments) = try await makeTalk(["a", "b"])
    try await database.notes.savePart(.init(index: 0, content: "x"), talkID: talk.id)
    _ = try await database.notes.claimNext(excluding: [])
    await #expect(throws: RepositoryError.notAllowed) {
      try await database.notes.restart(talkID: talk.id)
    }
    await #expect(throws: RepositoryError.notAllowed) {
      _ = try await database.talks.split(talk.id, from: segments[1].id)
    }
    #expect(try await database.notes.parts(talkID: talk.id).count == 1)
  }

  @Test("分割すると、区間と訳が欠けも重複もなく2つに分かれる")
  func split() async throws {
    let (talk, segments) = try await makeTalk(["a", "b", "c"])
    try await database.translations.enqueueMissing { _ in true }
    _ = try await database.translations.begin(
      try await database.translations.pending(excluding: [], limit: 10))
    try await database.translations.complete([segments[1].id: "訳"], model: "haiku")

    let second = try await database.talks.split(talk.id, from: segments[1].id)
    let first = try #require(try await database.talks.find(talk.id))
    #expect(first.end == second.start)
    #expect(second.start.seconds == 10)
    #expect(second.end == talk.end)
    #expect(second.startedAt == segments[1].startedAt)
    #expect(first.noteStatus == .pending)
    #expect(second.noteStatus == .pending)
    #expect(try await database.segments.all(talkID: first.id).map(\.id) == [segments[0].id])
    #expect(
      try await database.segments.all(talkID: second.id).map(\.id)
        == [segments[1].id, segments[2].id])
    #expect(
      try await database.translations.all(talkID: second.id).first?.text == "訳")
    // 最初の区間からは分けられない
    await #expect(throws: RepositoryError.notAllowed) {
      _ = try await database.talks.split(first.id, from: segments[0].id)
    }
  }

  @Test("訳の要らない文は、訳さずに完了とする")
  func enqueueTranslations() async throws {
    let (talk, segments) = try await makeTalk(["Hello", "こんにちは", nil])
    try await database.translations.enqueueMissing { !JapaneseText.isJapanese($0) }
    try await database.translations.enqueueMissing { _ in true }
    #expect(
      try await database.translations.pending(excluding: [], limit: 10).map(\.segmentID)
        == [segments[0].id])
    #expect(
      try await database.translations.all(talkID: talk.id).map(\.status) == [.pending, .done])
  }

  @Test("再起動すると、処理中のものが順番待ちに戻る")
  func requeue() async throws {
    let (talk, _) = try await makeTalk(["Hello"])
    try await database.translations.enqueueMissing { _ in true }
    let begun = try await database.translations.begin(
      try await database.translations.pending(excluding: [], limit: 10))
    #expect(begun.count == 1)
    let digest = try await database.digests.create(talkIDs: [talk.id, 9], at: date)
    #expect(digest.talkIDs == [talk.id, 9])
    _ = try await database.digests.claimNext(excluding: [])
    try await database.interruptedWork.requeueInterrupted()
    #expect(try await database.translations.pending(excluding: [], limit: 10).count == 1)
    #expect(try await database.digests.all().map(\.status) == [.pending])
  }
}
