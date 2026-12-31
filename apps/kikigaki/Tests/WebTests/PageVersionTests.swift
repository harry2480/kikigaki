import Foundation
import TestSupport
import Testing

@testable import Web

@Suite("画面の版")
struct PageVersionTests {
  @Test("中身が同じなら同じで、1つのファイルが変わると変わる")
  func changesWithContent() throws {
    let directory = try TemporaryDirectory()
    let file = directory.url.appendingPathComponent("main.js")
    try Data("古い".utf8).write(to: file)
    let old = PublicFiles(directory.url).version
    #expect(PublicFiles(directory.url).version == old)
    try Data("新しい".utf8).write(to: file)
    #expect(PublicFiles(directory.url).version != old)
  }
}
