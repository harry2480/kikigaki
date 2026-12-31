import Foundation
import Hummingbird
import NIOCore

/// 画面のファイル。
///
/// 初めに読んだ一覧にある名前だけを返す。要求の文字からファイルの場所を作らないので、
/// `..`、`\`、ドライブ名、Windowsの特別な名前（NULなど）を使っても、ほかのファイルは読めない。
/// Hummingbirdに付くものは、Windowsでは動かない。
struct PublicFiles: FileProvider {
  struct Attributes: FileMiddlewareFileAttributes {
    let isFolder: Bool
    let size: Int
    let modificationDate: Date
  }

  private let files: [String: URL]
  /// 中身が変わると変わる印。開いたままの画面が、古くなったことに気付くために使う。
  let version: String

  init(_ directory: URL) {
    let names = (try? FileManager.default.subpathsOfDirectory(atPath: directory.path)) ?? []
    var files: [String: URL] = [:]
    for name in names {
      let path = name.replacingOccurrences(of: "\\", with: "/")
      files["/" + path] = directory.appendingPathComponent(path)
    }
    files["/"] = directory
    self.files = files
    // FNV-1a。起動し直しても同じ中身なら同じ値になるよう、SwiftのHasherは使わない
    var hash: UInt64 = 0xcbf2_9ce4_8422_2325
    for (name, url) in files.sorted(by: { $0.key < $1.key }) {
      for byte in name.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
      for byte in (try? Data(contentsOf: url)) ?? Data() {
        hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3
      }
    }
    version = String(hash, radix: 16)
  }

  func getFileIdentifier(_ path: String) -> URL? { files[path] }

  func getAttributes(id: URL) async throws -> Attributes? {
    guard let values = try? FileManager.default.attributesOfItem(atPath: id.path) else {
      return nil
    }
    return Attributes(
      isFolder: values[.type] as? FileAttributeType == .typeDirectory,
      size: (values[.size] as? NSNumber)?.intValue ?? 0,
      modificationDate: values[.modificationDate] as? Date ?? Date(timeIntervalSince1970: 0))
  }

  func loadFile(id: URL, context: some RequestContext) async throws -> ResponseBody {
    ResponseBody(byteBuffer: ByteBuffer(bytes: try Data(contentsOf: id)))
  }

  func loadFile(
    id: URL, range: ClosedRange<Int>, context: some RequestContext
  ) async throws -> ResponseBody {
    let data = try Data(contentsOf: id)
    guard range.lowerBound < data.count else { throw HTTPError(.rangeNotSatisfiable) }
    let end = min(range.upperBound, data.count - 1)
    return ResponseBody(byteBuffer: ByteBuffer(bytes: data[range.lowerBound...end]))
  }
}
