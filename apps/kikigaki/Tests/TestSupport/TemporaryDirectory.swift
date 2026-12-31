import Foundation

/// テストごとの一時フォルダ。`~/Kikigaki` には触れない。
public final class TemporaryDirectory: Sendable {
  public let url: URL

  public init() throws {
    url = FileManager.default.temporaryDirectory
      .appendingPathComponent("kikigaki-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  }

  deinit {
    try? FileManager.default.removeItem(at: url)
  }

  public func path(_ name: String) -> String { url.appendingPathComponent(name).path }
}

/// 外のプログラムの代わりに、シェルスクリプトを動かせるか。Windowsではできない。
#if os(Windows)
  public let canRunShellScripts = false
#else
  public let canRunShellScripts = true
#endif
