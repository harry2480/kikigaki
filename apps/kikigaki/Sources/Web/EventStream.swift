import Application
import Foundation
import Hummingbird

/// 1つの画面へ、変化を送り続ける。
///
/// 0.5秒ごとに自分から読みに行くため、画面が遅くても録音や文字起こしは待たない。
/// 書きかけの文と答えが変わったときだけは、次の回を待たずに送る。
struct EventStream {
  static let interval = Duration.milliseconds(500)
  /// 書きかけの文と答えが変わったかを調べる間隔。
  static let draftInterval = Duration.milliseconds(50)
  /// 変化が無いときも、この回数ごとに送り、切れた接続に気付く。
  static let heartbeat = 30

  let service: KikigakiService
  var cursor: String

  func write(to writer: inout any ResponseBodyWriter) async throws {
    var cursor = cursor
    var lastLive: LiveResponse?
    var lastAnswer: AnswerDraft?
    var idle = 0
    // 切れたら1秒後につなぎ直させる
    try await writer.write(ByteBuffer(string: "retry: 1000\n\n"))
    while !Task.isCancelled {
      var output = ""
      // DBを一時的に読めないときは、次の回に同じ所から読み直す
      if let result = try? await read(after: cursor) {
        cursor = result.cursor
        output += result.output
      }
      let draft = service.latestDraft
      let live = LiveResponse(await service.live())
      if live != lastLive {
        lastLive = live
        output += try Self.message("live", encode(live))
      }
      idle = output.isEmpty ? idle + 1 : 0
      if idle >= Self.heartbeat {
        idle = 0
        output = ":\n\n"
      }
      if !output.isEmpty { try await writer.write(ByteBuffer(string: output)) }
      let next = ContinuousClock.now + Self.interval
      while ContinuousClock.now < next, service.latestDraft == draft {
        if let answer = service.latestAnswer, answer != lastAnswer {
          lastAnswer = answer
          let message = try Self.message("answer", encode(AnswerResponse(answer)))
          try await writer.write(ByteBuffer(string: message))
        }
        try await Task.sleep(for: Self.draftInterval)
      }
    }
    try await writer.finish(nil)
  }

  private func read(after cursor: String) async throws -> (cursor: String, output: String) {
    guard let updates = try await service.updates(after: cursor) else {
      // 続きが分からない。画面にすべて読み直させる
      let latest = await service.cursor
      return (latest, try Self.message("reset", Data("{}".utf8), id: latest))
    }
    let response = UpdatesResponse(updates)
    guard !response.isEmpty else { return (updates.cursor, "") }
    return (
      updates.cursor, try Self.message("updates", encode(response), id: updates.cursor)
    )
  }

  /// JSONは改行を含まないので、1行で送れる。
  private static func message(_ event: String, _ data: Data, id: String? = nil) throws -> String {
    let id = id.map { "id: \($0)\n" } ?? ""
    return "\(id)event: \(event)\ndata: \(String(decoding: data, as: UTF8.self))\n\n"
  }
}
