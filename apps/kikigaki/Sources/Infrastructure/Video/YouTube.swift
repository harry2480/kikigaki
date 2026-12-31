import Domain
import Foundation

/// 導入済みのyt-dlpで、YouTubeの情報と音を受け取る。
public struct YouTube: VideoSite {
  struct Programs: Sendable {
    let ytDlp: URL?
    let ffmpeg: URL?
  }

  /// 配信中なら、`sound` に音の場所が入る。
  struct Listing: Equatable, Sendable {
    let video: Video
    let sound: URL?
  }

  private struct Output: Decodable {
    let title: String?
    let liveStatus: String?
    let releaseTimestamp: Double?
    let timestamp: Double?
    let duration: Double?
    let url: String?
  }

  /// 利用者の設定、追加の部品、保存した記録を使わず、いつも同じ動きにする。
  private static let common = [
    "--ignore-config", "--no-plugin-dirs", "--no-cache-dir", "--no-playlist", "--no-warnings",
  ]
  private static let marker = "KIKIGAKI"

  let findPrograms: @Sendable () -> Programs
  private let folder: URL

  public init() {
    self.init(
      findPrograms: {
        .init(
          ytDlp: ExecutableFinder.find(ExecutableFinder.ytDlpCandidates),
          ffmpeg: ExecutableFinder.find(ExecutableFinder.ffmpegCandidates))
      })
  }

  init(
    folder: URL = FileManager.default.temporaryDirectory.appendingPathComponent("kikigaki-video"),
    findPrograms: @escaping @Sendable () -> Programs
  ) {
    self.folder = folder
    self.findPrograms = findPrograms
  }

  public func find(_ link: VideoLink) async throws -> Video {
    let video = try await look(link).video
    // 録音を始めてから、足りないと分かることのないようにする
    if video.state == .live, findPrograms().ffmpeg == nil {
      throw VideoSiteError.notInstalled("ffmpeg")
    }
    return video
  }

  func look(_ link: VideoLink) async throws -> Listing {
    let result = try await run(
      [
        // 映像の付いた形しか無い配信では、音の質が落ちない一番小さい映像を選ぶ
        "-f", "ba/b[height<=360]/w", "--skip-download", "--ignore-no-formats-error", "--print",
        "%(.{title,live_status,release_timestamp,timestamp,duration,url})j",
      ], link, timeout: 60)
    guard result.exitCode == 0, let listing = Self.listing(result.output) else {
      throw VideoSiteError.unavailable
    }
    return listing
  }

  static func listing(_ data: Data) -> Listing? {
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    guard let output = try? decoder.decode(Output.self, from: data) else { return nil }
    let state: Video.State =
      switch output.liveStatus {
      case "is_live": .live
      case "is_upcoming": .upcoming
      default: .finished
      }
    let video = Video(
      title: output.title ?? "", state: state,
      startedAt: (output.releaseTimestamp ?? output.timestamp).map(
        Date.init(timeIntervalSince1970:)),
      seconds: output.duration)
    return Listing(video: video, sound: state == .live ? output.url.flatMap(soundURL) : nil)
  }

  /// ffmpegに渡してよい場所か。
  static func soundURL(_ text: String) -> URL? {
    guard let url = URL(string: text), url.scheme == "https", let host = url.host?.lowercased(),
      ["googlevideo.com", "youtube.com"].contains(where: { host == $0 || host.hasSuffix(".\($0)") })
    else { return nil }
    return url
  }

  public func download(
    _ link: VideoLink, onProgress: @escaping @Sendable (Double?) -> Void
  ) async throws -> URL {
    let place = folder.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
    do {
      let result = try await run(
        [
          // M4Aなら、ffmpegが無くてもmacOSで読める
          "-f", "ba[ext=m4a]/ba/b", "--no-part", "--newline", "--progress", "--progress-template",
          "download:\(Self.marker) %(progress.downloaded_bytes)s "
            + "%(progress.total_bytes,progress.total_bytes_estimate)s",
          "-o", place.path.replacingOccurrences(of: "%", with: "%%") + "/sound.%(ext)s",
        ], link, timeout: 6 * 3_600
      ) { data in
        // 行の途中で切れて届いた分は、次の行で追いつく
        for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
          if let part = Self.progress(line) { onProgress(part) }
        }
      }
      try Task.checkCancellation()
      let files = try FileManager.default.contentsOfDirectory(
        at: place, includingPropertiesForKeys: nil)
      guard result.exitCode == 0, files.count == 1 else { throw VideoSiteError.unavailable }
      return files[0]
    } catch {
      try? FileManager.default.removeItem(at: place)
      throw error
    }
  }

  static func progress(_ line: some StringProtocol) -> Double? {
    let parts = line.split(separator: " ")
    guard parts.count == 3, parts[0] == marker, let done = Double(parts[1]),
      let total = Double(parts[2]), total > 0
    else { return nil }
    return min(1, max(0, done / total))
  }

  public func discard(_ file: URL) {
    try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
  }

  private func run(
    _ arguments: [String], _ link: VideoLink, timeout: TimeInterval,
    onOutput: (@Sendable (Data) -> Void)? = nil
  ) async throws -> ProcessResult {
    guard let ytDlp = findPrograms().ytDlp else { throw VideoSiteError.notInstalled("yt-dlp") }
    do {
      return try await ProcessRunner.run(
        ytDlp, arguments: Self.common + arguments + ["--", link.url],
        environment: ExecutableFinder.environment(),
        directory: FileManager.default.temporaryDirectory, timeout: timeout, onOutput: onOutput)
    } catch {
      throw VideoSiteError.unavailable
    }
  }
}
