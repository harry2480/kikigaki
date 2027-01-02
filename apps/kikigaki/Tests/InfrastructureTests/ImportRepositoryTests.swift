import Domain
import Foundation
import TestSupport
import Testing

@testable import Infrastructure

@Suite("終わっていない取り込みの保存")
struct ImportRepositoryTests {
  private let database: AppDatabase
  private let directory: TemporaryDirectory
  private let ended = Date(timeIntervalSince1970: 1_800_000_000)

  init() throws {
    directory = try TemporaryDirectory()
    database = try AppDatabase(path: directory.path("data.sqlite"))
  }

  private func request(_ source: ImportRequest.Source) -> ImportRequest {
    ImportRequest(
      source: source, name: "催し", language: .english, firstEndedAt: ended, hasManyTalks: true)
  }

  @Test("段階と始めた回数を覚え、講演になると消える。2回は講演にできない")
  func stages() async throws {
    let link = try #require(VideoLink(id: "abcDEF_-123"))
    let video = try await database.imports.add(request(.video(link)))
    let files = try await database.imports.add(request(.files(["b.m4a", "a.mp4"])))
    #expect(try await database.imports.all() == [video, files])
    try await database.imports.begin(files.id)
    let audio = StoredAudioFile(name: "a.wav", length: .init(seconds: 20), modifiedAt: ended)
    await #expect(throws: RepositoryError.notFound) {
      try await database.imports.complete(files.id, ranges: [], keys: [], at: ended)
    }
    try await database.imports.setAudio(audio, id: files.id)
    let saved = try #require(try await database.imports.all().last)
    #expect(saved.request == files.request)
    #expect(saved.audio == audio)
    #expect(saved.attempts == 1)
    try await database.interruptedWork.prepareToQuit()
    #expect(try await database.imports.all().last?.attempts == 0)

    let range = try #require(AudioRange(start: .init(seconds: 5), end: .init(seconds: 9)))
    let talk = try await database.imports.complete(
      files.id, ranges: [range], keys: [], at: ended)
    #expect(try await database.talks.find(talk.id) == talk)
    #expect(talk.name == "催し")
    #expect(talk.startedAt == ended.addingTimeInterval(-20))
    #expect(talk.end == audio.length)
    #expect(talk.divisionStatus == .pending)
    let segments = try await database.segments.all(talkID: talk.id)
    #expect(segments.map(\.range) == [range])
    #expect(segments.first?.startedAt == ended.addingTimeInterval(-15))
    let session = try #require(try await database.sessions.find(talk.sessionID))
    #expect(session.endedAt == ended)
    #expect(session.audioFile == "a.wav")
    await #expect(throws: RepositoryError.notFound) {
      try await database.imports.complete(files.id, ranges: [], keys: [], at: ended)
    }
    try await database.imports.remove(video.id)
    #expect(try await database.imports.all().isEmpty)
  }

  @Test("起動したときは、続きに使うファイルだけを残す")
  func keepsUploads() throws {
    let store = try WAVFileStore(directory: directory.url.appendingPathComponent("audio"))
    let kept = try store.makeUpload(fileName: "a.m4a")
    let other = try store.makeUpload(fileName: "b.m4a")
    // 作り直しても消えない
    let reopened = try WAVFileStore(directory: store.directory)
    reopened.discardUploads(except: [kept.lastPathComponent])
    #expect(FileManager.default.fileExists(atPath: kept.path))
    #expect(!FileManager.default.fileExists(atPath: other.path))
    #expect(reopened.upload(named: kept.lastPathComponent).path == kept.path)
    #expect(reopened.upload(named: "../../x").path == reopened.upload(named: "x").path)
  }
}
