import Application
import Domain
import Foundation
import Infrastructure
import TestSupport
import Web

// 偽のマイク、文字起こし、Claudeで、本物の画面とDBを動かす。
// 使い方: swift run Demo [受け付け番号] [文字起こしとClaudeにかける秒数]
let port = CommandLine.arguments.dropFirst().first.flatMap { Int($0) } ?? WebServer.defaultPort
let delay = Duration.seconds(CommandLine.arguments.dropFirst(2).first.flatMap { Double($0) } ?? 0)
let directory = try TemporaryDirectory()
let folder = try KikigakiFolder(root: directory.url)
let database = try AppDatabase(path: folder.database.path)

struct BrokenDetector: SpeechDetector {
  func hasSpeech(_ samples: [Int16]) async throws -> Bool { throw CaptureError.failed("なし") }
}

/// 進み具合の表示を見られるように、返事を遅らせる。
struct SlowModel: LanguageModel {
  let base: FakeLanguageModel

  func respond(to request: LanguageModelRequest) async throws -> String {
    try await Task.sleep(for: delay)
    if let onText = request.onText {
      // 質問の答えは、少しずつ出して、途中で止められるようにする
      let text =
        "この講演の要点は、評価が大事だということです。\n\n- 1つ目の根拠\n- 2つ目の根拠\n\n以上です。\n\n@@@続きの質問@@@\n- 評価はどう進めますか?\n- 1つ目の根拠をもっと詳しく教えて\n- 質疑では何が話されましたか?"
      for end in text.indices {
        onText(String(text[...end]))
        try await Task.sleep(for: delay / 20)
      }
      return text
    }
    return try await base.respond(to: request)
  }
}

struct SlowTranscriber: Transcriber {
  let base: FakeTranscriber

  func prepare() async throws { try await base.prepare() }
  func transcribe(_ samples: [Int16], language: SpeechLanguage) async throws -> String {
    try await Task.sleep(for: delay)
    return try await base.transcribe(samples, language: language)
  }
  func draft(_ samples: [Int16], language: SpeechLanguage) async throws -> String {
    try await base.draft(samples, language: language)
  }
  func unload() async { await base.unload() }
}

/// 話し声の代わりの音を、実際の速さで流し続ける。
final class LoopingCapture: AudioCapture {
  private let base = FakeCapture()
  private let task = Locked<Task<Void, Never>?>(nil)

  func sources() -> [AudioSource] { base.sources() }

  func start(source: AudioSource) async throws -> AsyncStream<CaptureEvent> {
    let stream = try await base.start(source: source)
    let phrase = Sound.voice(5.2) + Sound.silence(1)
    task.withLock {
      $0 = Task { [base] in
        var offset = 0
        while !Task.isCancelled {
          let end = min(offset + 1_600, phrase.count)
          base.send(.samples(Array(phrase[offset..<end])))
          offset = end == phrase.count ? 0 : end
          try? await Task.sleep(for: .milliseconds(100))
        }
      }
    }
    return stream
  }

  func stop() async {
    task.withLock { $0?.cancel() }
    await base.stop()
  }
}

let model = FakeLanguageModel()
model.doubts.withLock {
  $0 = ["evaluation": ["observability", "validation"], "agents": ["agencies"], "質問": ["設問"]]
}
// 自動で直した所も見られるようにする
model.sureDoubts.withLock { $0 = ["agents"] }
model.talkLength.withLock { $0 = 4 }
let audio = try WAVFileStore(directory: folder.audio)
let service = KikigakiService(
  .init(
    capture: LoopingCapture(), monitorCapture: LoopingCapture(),
    audio: audio, importer: audio, videoSite: FakeVideoSite(), sleepPreventer: FakeSleepPreventer(),
    makeDetector: { BrokenDetector() },
    transcriber: SlowTranscriber(
      base: FakeTranscriber(sentences: [
        "Thank you all for coming. Today I want to talk about building reliable agents.",
        "The first thing we learned is that <b>evaluation</b> matters more than the model.",
        "日本語の質問も受け付けます。",
      ])),
    diarizer: FakeDiarizer(),
    languageModel: SlowModel(base: model), network: FakeNetwork(), device: FakeDevice(),
    external: FakeExternalServices(), owner: FakeOwnerStore(),
    noteStore: MarkdownNoteStore(directory: folder.notes),
    log: FileActivityLog(directory: folder.logs),
    sessions: database.sessions, talks: database.talks, segments: database.segments,
    pauses: database.pauses, speakers: database.speakers,
    doubts: database.doubts, divisions: database.divisions, terms: database.terms,
    imports: database.imports, notes: database.notes,
    translations: database.translations, digests: database.digests,
    questions: database.questions, photos: database.photos,
    photoStore: FilePhotoStore(directory: folder.photos),
    // 利用者のゴミ箱には入れない
    discarder: TrashDiscarder(folder: folder) { try FileManager.default.removeItem(at: $0) },
    interruptedWork: database.interruptedWork))
await service.launch()
try await WebServer(service: service, port: port).run {
  print("http://127.0.0.1:\(port)")
}
