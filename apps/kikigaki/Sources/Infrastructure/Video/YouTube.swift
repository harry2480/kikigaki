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
  let folder: URL

  /// - Parameter folder: 受け取りかけの音を置く、このためだけのフォルダ。ほかのものは消す。
  public init(
    folder: URL = FileManager.default.temporaryDirectory.appendingPathComponent("kikigaki-video")
  ) {
    self.init(
      folder: folder,
      findPrograms: {
        .init(
          ytDlp: ExecutableFinder.find(ExecutableFinder.ytDlpCandidates),
          ffmpeg: ExecutableFinder.find(ExecutableFinder.ffmpegCandidates))
      })
  }

  init(folder: URL, findPrograms: @escaping @Sendable () -> Programs) {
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

  /// 最初から受け取れる形の音。
  static let fromStart = [
    "--live-from-start", "-f", "ba[ext=m4a][protocol=http_dash_segments_generator]",
  ]

  public func canPlayFromStart(_ link: VideoLink) async throws -> Bool {
    let result = try await run(
      Self.fromStart + ["--skip-download", "--print", "%(format_id)s"], link, timeout: 60)
    return result.exitCode == 0 && !result.output.isEmpty
  }

  /// 配信の最初からの音を、標準出力に流す。
  func feederFromStart(_ link: VideoLink) -> Feeder? {
    findPrograms().ytDlp.map {
      // 並べて受け取ると、追いつくまで何も出てこない。1つずつ受け取る
      Feeder(
        executable: $0,
        arguments: Self.common + Self.fromStart + ["-N", "1", "-o", "-", "--", link.url])
    }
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
    // 続きから受け取れるよう、同じ動画はいつも同じ場所に置く
    let place = folder.appendingPathComponent(link.id)
    try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
    let result = try await run(
      [
        // M4Aなら、ffmpegが無くてもmacOSで読める
        "-f", "ba[ext=m4a]/ba/b", "--newline", "--progress", "--progress-template",
        "download:\(Self.marker) %(progress.downloaded_bytes)s "
          + "%(progress.total_bytes,progress.total_bytes_estimate)s",
        // 前と違う形が選ばれたときに、別の形の続きへ書かない
        "-o", place.path.replacingOccurrences(of: "%", with: "%%") + "/%(format_id)s.%(ext)s",
      ], link, timeout: 6 * 3_600
    ) { data in
      // 行の途中で切れて届いた分は、次の行で追いつく
      for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
        if let part = Self.progress(line) { onProgress(part) }
      }
    }
    try Task.checkCancellation()
    // 受け取りかけのものには「.part」などが付く
    let files = try FileManager.default.contentsOfDirectory(
      at: place, includingPropertiesForKeys: nil
    ).filter { !$0.lastPathComponent.contains(".part") && $0.pathExtension != "ytdl" }
    guard result.exitCode == 0, files.count == 1 else { throw VideoSiteError.unavailable }
    return files[0]
  }

  static func progress(_ line: some StringProtocol) -> Double? {
    let parts = line.split(separator: " ")
    guard parts.count == 3, parts[0] == marker, let done = Double(parts[1]),
      let total = Double(parts[2]), total > 0
    else { return nil }
    return min(1, max(0, done / total))
  }

  public func discardDownloads(except links: [VideoLink]) {
    let kept = Set(links.map(\.id))
    let places = try? FileManager.default.contentsOfDirectory(
      at: folder, includingPropertiesForKeys: nil)
    for place in places ?? [] where !kept.contains(place.lastPathComponent) {
      try? FileManager.default.removeItem(at: place)
    }
  }

  public func version() async throws -> String {
    guard let ytDlp = findPrograms().ytDlp else { throw VideoSiteError.notInstalled("yt-dlp") }
    let result = try await ProcessRunner.run(
      ytDlp, arguments: ["--ignore-config", "--version"],
      environment: ExecutableFinder.environment(),
      directory: FileManager.default.temporaryDirectory, timeout: 30)
    let version = String(decoding: result.output, as: UTF8.self)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard result.exitCode == 0, !version.isEmpty else { throw VideoSiteError.unavailable }
    return version
  }

  /// 更新に使うプログラム。
  struct Updater: Equatable {
    let program: URL
    let arguments: [String]
    /// 利用者がターミナルで行うときの書き方。
    let command: String
    /// 新しくするものが無いときの、0ではない終わり方。
    var upToDateCode: Int32?
  }

  /// 入れたときと同じ方法で更新する。違う方法で置き換えると、元の管理から外れてしまう。
  static func updater(for ytDlp: URL) -> Updater {
    let place = ytDlp.resolvingSymlinksInPath().path
    if let cellar = place.range(of: "/Cellar/yt-dlp/") {
      return Updater(
        program: URL(fileURLWithPath: place[..<cellar.lowerBound] + "/bin/brew"),
        arguments: ["upgrade", "--formula", "yt-dlp"], command: "brew upgrade yt-dlp")
    }
    if "\(ytDlp.path) \(place)".contains("WinGet") {
      return Updater(
        program: ExecutableFinder.home.appendingPathComponent(
          "AppData/Local/Microsoft/WindowsApps/winget.exe"),
        arguments: [
          "upgrade", "--id", "yt-dlp.yt-dlp", "--exact", "--source", "winget",
          "--disable-interactivity",
        ], command: "winget upgrade yt-dlp.yt-dlp",
        upToDateCode: Int32(bitPattern: 0x8A15_002B))
    }
    // 1つのファイルで配られている版は、自分で新しくなれる。pipなどで入れた版は失敗する
    return Updater(
      program: ytDlp, arguments: ["--ignore-config", "--update"], command: "yt-dlp -U")
  }

  public func update() async throws {
    guard let ytDlp = findPrograms().ytDlp else { throw VideoSiteError.notInstalled("yt-dlp") }
    let updater = Self.updater(for: ytDlp)
    // 途中で止めると壊れることがあるため、長く待つ
    let result = try? await ProcessRunner.run(
      updater.program, arguments: updater.arguments,
      environment: ExecutableFinder.environment(),
      directory: FileManager.default.temporaryDirectory, timeout: 3_600)
    guard let result, !result.isTimedOut,
      result.exitCode == 0 || result.exitCode == updater.upToDateCode
    else { throw VideoSiteError.notUpdated(updater.command) }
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
