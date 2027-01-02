import Domain
import Foundation
import TestSupport
import Testing

@testable import Infrastructure

@Suite("YouTubeの受け取り")
struct YouTubeTests {
  private let directory: TemporaryDirectory
  private let link: VideoLink

  init() throws {
    directory = try TemporaryDirectory()
    link = try #require(VideoLink(id: "abcDEF_-123"))
  }

  /// yt-dlpとffmpegの代わりに動くシェルスクリプト。
  private func youTube(ytDlp: String, ffmpeg: String = "exit 1") throws -> YouTube {
    func script(_ name: String, _ body: String) throws -> URL {
      let url = directory.url.appendingPathComponent(name)
      try Data("#!/bin/sh\n\(body)\n".utf8).write(to: url)
      try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
      return url
    }
    let programs = YouTube.Programs(
      ytDlp: try script("yt-dlp", ytDlp), ffmpeg: try script("ffmpeg", ffmpeg))
    return YouTube(folder: directory.url.appendingPathComponent("videos")) { programs }
  }

  @Test("動画、配信中、これからの配信を見分け、時刻は配信の始まりを先に使う")
  func listing() throws {
    func read(_ json: String) -> YouTube.Listing? { YouTube.listing(Data(json.utf8)) }
    let live = try #require(
      read(
        #"{"title":"配信","live_status":"is_live","release_timestamp":20,"timestamp":10,"url":"https://manifest.googlevideo.com/a.m3u8"}"#
      ))
    #expect(live.video.state == .live)
    #expect(live.video.startedAt == Date(timeIntervalSince1970: 20))
    #expect(live.sound?.host == "manifest.googlevideo.com")
    #expect(read(#"{"title":"x","live_status":"is_upcoming"}"#)?.video.state == .upcoming)
    for status in ["not_live", "was_live", "post_live"] {
      let ended = read(#"{"title":"x","live_status":"\#(status)","duration":19}"#)
      #expect(ended?.video.state == .finished)
      #expect(ended?.video.seconds == 19)
    }
    #expect(read("ERROR") == nil)
  }

  @Test("音の場所は、YouTubeのhttpsだけを使う")
  func soundURL() {
    #expect(YouTube.soundURL("https://rr1.googlevideo.com/x") != nil)
    for text in [
      "http://rr1.googlevideo.com/x", "file:///etc/passwd", "https://evilgooglevideo.com/x",
      "https://googlevideo.com.example.com/x", "concat:a|b",
    ] {
      #expect(YouTube.soundURL(text) == nil)
    }
  }

  @Test("進み具合を読む。大きさが分からない間は知らせない")
  func progress() {
    #expect(YouTube.progress("KIKIGAKI 50 200") == 0.25)
    #expect(YouTube.progress("KIKIGAKI 50 200.0") == 0.25)
    #expect(YouTube.progress("KIKIGAKI 50 NA") == nil)
    #expect(YouTube.progress("[download] 50 200") == nil)
  }

  @Test("音のファイルを受け取り、使い終わると何も残さない", .enabled(if: canRunShellScripts))
  func downloads() async throws {
    // 「-o」の次の引数に、決まった名前で書く
    let site = try youTube(
      ytDlp: """
        printf '%s\\n' "$@" > "\(directory.path("arguments"))"
        while [ "$1" != "-o" ]; do shift; done
        echo 'KIKIGAKI 1 4'
        cd "$(dirname "$2")"
        # 1回目は途中で失敗し、2回目はその続きを書く
        printf so >> sound.m4a.part
        if [ "$(wc -c < sound.m4a.part)" -lt 4 ]; then exit 1; fi
        mv sound.m4a.part sound.m4a
        echo 'KIKIGAKI 4 4'
        """)
    await #expect(throws: VideoSiteError.unavailable) { try await site.download(link) { _ in } }
    #expect(try leftovers() == [link.id])
    let seen = Locked<[Double?]>([])
    let file = try await site.download(link) { part in seen.withLock { $0.append(part) } }
    #expect(try Data(contentsOf: file) == Data("soso".utf8))
    #expect(file.pathExtension == "m4a")
    #expect(seen.current == [0.25, 1])
    let arguments = try String(contentsOfFile: directory.path("arguments"), encoding: .utf8)
      .split(separator: "\n").map(String.init)
    #expect(arguments.first == "--ignore-config")
    #expect(Array(arguments.suffix(2)) == ["--", link.url])
    site.discardDownloads(except: [link])
    #expect(try leftovers() == [link.id])
    site.discardDownloads(except: [])
    #expect(try leftovers().isEmpty)

    let broken = try youTube(ytDlp: "exit 1")
    await #expect(throws: VideoSiteError.unavailable) {
      try await broken.download(link) { _ in }
    }
    let missing = YouTube(folder: directory.url) { .init(ytDlp: nil, ffmpeg: nil) }
    await #expect(throws: VideoSiteError.notInstalled("yt-dlp")) { try await missing.find(link) }
  }

  @Test("受け取りをやめると、すぐに終わる", .enabled(if: canRunShellScripts))
  func cancels() async throws {
    let site = try youTube(ytDlp: "exec sleep 30")
    let task = Task { try await site.download(link) { _ in } }
    try await Task.sleep(for: .milliseconds(300))
    let start = ContinuousClock.now
    task.cancel()
    await #expect(throws: (any Error).self) { try await task.value }
    #expect(ContinuousClock.now - start < .seconds(5))
  }

  private func leftovers() throws -> [String] {
    try FileManager.default.contentsOfDirectory(
      atPath: directory.url.appendingPathComponent("videos").path)
  }

  @Test("配信が切れるとつなぎ直し、終わったと2回分かってから終える", .enabled(if: canRunShellScripts))
  func followsBroadcast() async throws {
    // 1回目と2回目は配信中、3回目からは終わった配信
    let site = try youTube(
      ytDlp: """
        echo x >> "\(directory.path("looks"))"
        if [ "$(wc -l < "\(directory.path("looks"))")" -le 2 ]; then
          echo '{"title":"x","live_status":"is_live","url":"https://a.googlevideo.com/x"}'
        else
          echo '{"title":"x","live_status":"was_live"}'
        fi
        """,
      ffmpeg: "printf '\\001\\000\\002'; sleep 0.1; printf '\\000'; exit 1")
    let capture = BroadcastCapture(base: FakeCapture(), youTube: site, retrySeconds: 0.05)
    let source = AudioSource(id: link.id, name: "配信", kind: .broadcast)
    var samples: [Int16] = []
    var last: CaptureEvent?
    for await event in try await capture.start(source: source) {
      if case .samples(let part) = event { samples += part }
      last = event
    }
    #expect(samples == [1, 2, 1, 2])
    guard case .ended = last else {
      Issue.record("終わりが伝わらない")
      return
    }
    let looks = try String(contentsOfFile: directory.path("looks"), encoding: .utf8)
    #expect(looks.split(separator: "\n").count == 4)
    await capture.stop()
  }

  @Test("最初から受け取る配信が切れると、渡した分を飛ばして続きを渡す", .enabled(if: canRunShellScripts))
  func followsFromStart() async throws {
    // 音を流すたびに、最初から1つずつ長くなる。3回目に最後まで流れて、配信が終わる
    let runs = directory.path("runs")
    let site = try youTube(
      ytDlp: """
        case "$*" in
        *--live-from-start*)
          echo x >> "\(runs)"; touch left
          case "$(wc -l < "\(runs)" | tr -d ' ')" in
            1) printf 'a\\000b\\000'; exit 1 ;;
            2) printf 'a\\000'; exit 1 ;;
            *) printf 'a\\000b\\000c\\000' ;;
          esac ;;
        *)
          if [ "$(cat "\(runs)" 2>/dev/null | wc -l)" -lt 3 ]; then
            echo '{"title":"x","live_status":"is_live"}'
          else
            echo '{"title":"x","live_status":"was_live"}'
          fi ;;
        esac
        """, ffmpeg: "exec cat")
    let capture = BroadcastCapture(base: FakeCapture(), youTube: site, retrySeconds: 0.05)
    var samples: [Int16] = []
    var hasEnded = false
    for await event in try await capture.start(
      source: .init(id: link.id, name: "配信", kind: .broadcastFromStart))
    {
      if case .samples(let part) = event { samples += part }
      if case .ended = event { hasEnded = true }
    }
    #expect(samples == [97, 98, 99])
    #expect(hasEnded)
    #expect(try leftovers().isEmpty)
  }

  @Test("最初から受け取る途中でも、停止で両方のプログラムが終わる", .enabled(if: canRunShellScripts))
  func stopsFromStart() async throws {
    let site = try youTube(
      ytDlp: """
        case "$*" in
        *--live-from-start*) echo $$ > "\(directory.path("pid"))"; printf ab; exec sleep 30 ;;
        *) echo '{"title":"x","live_status":"is_live"}' ;;
        esac
        """, ffmpeg: "exec cat")
    let capture = BroadcastCapture(base: FakeCapture(), youTube: site, retrySeconds: 0.05)
    let stream = try await capture.start(
      source: .init(id: link.id, name: "配信", kind: .broadcastFromStart))
    for await event in stream { if case .samples = event { break } }
    await capture.stop()
    #if !os(Windows)
      let text = try String(contentsOfFile: directory.path("pid"), encoding: .utf8)
      let pid = try #require(Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)))
      #expect(kill(pid, 0) != 0)
    #endif
    #expect(try leftovers().isEmpty)
  }

  @Test("配信の途中でも、停止はすぐに終わる。ほかの録音元はそのまま渡す", .enabled(if: canRunShellScripts))
  func stopsBroadcast() async throws {
    let site = try youTube(
      ytDlp: #"echo '{"title":"x","live_status":"is_live","url":"https://a.googlevideo.com/x"}'"#,
      ffmpeg: "echo $$ > \"\(directory.path("pid"))\"; printf ab; exec sleep 30")
    let base = FakeCapture()
    let capture = BroadcastCapture(base: base, youTube: site, retrySeconds: 0.05)
    let stream = try await capture.start(
      source: .init(id: link.id, name: "配信", kind: .broadcast))
    #expect(try await eventually { FileManager.default.fileExists(atPath: directory.path("pid")) })
    let start = ContinuousClock.now
    await capture.stop()
    for await _ in stream {}
    // 30秒動き続けるプログラムを待たない。混んだCIでも落ちないよう、余裕を持たせる
    #expect(ContinuousClock.now - start < .seconds(5))
    #if !os(Windows)
      let text = try String(contentsOfFile: directory.path("pid"), encoding: .utf8)
      let pid = try #require(Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)))
      #expect(try await eventually { kill(pid, 0) != 0 })
    #endif
    #expect(base.startCount.current == 0)

    _ = try await capture.start(source: FakeCapture.builtIn)
    #expect(base.source.current == FakeCapture.builtIn)
    await capture.stop()
    #expect(base.stopCount.current == 1)
  }

  @Test("入れたときと同じ方法で更新する", .enabled(if: canRunShellScripts))
  func updates() async throws {
    // Homebrewと同じ置き方。yt-dlpは、置かれた版を答える
    let bin = directory.url.appendingPathComponent("bin")
    let cellar = directory.url.appendingPathComponent("Cellar/yt-dlp/1/bin")
    for folder in [bin, cellar] {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    func script(_ url: URL, _ body: String) throws {
      try Data("#!/bin/sh\n\(body)\n".utf8).write(to: url)
      try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }
    let version = directory.path("version")
    try Data("2026.01.01\n".utf8).write(to: URL(fileURLWithPath: version))
    try script(cellar.appendingPathComponent("yt-dlp"), "cat '\(version)'")
    let link = bin.appendingPathComponent("yt-dlp")
    try FileManager.default.createSymbolicLink(
      at: link, withDestinationURL: cellar.appendingPathComponent("yt-dlp"))
    let brew = bin.appendingPathComponent("brew")
    try script(brew, "[ \"$*\" = 'upgrade --formula yt-dlp' ] && echo 2026.02.02 > '\(version)'")
    let site = YouTube(folder: directory.url) { .init(ytDlp: link, ffmpeg: nil) }
    #expect(try await site.version() == "2026.01.01")
    try await site.update()
    #expect(try await site.version() == "2026.02.02")
    try script(brew, "exit 1")
    await #expect(throws: VideoSiteError.notUpdated("brew upgrade yt-dlp")) {
      try await site.update()
    }

    let single = YouTube.updater(for: directory.url.appendingPathComponent("yt-dlp"))
    #expect(single.arguments == ["--ignore-config", "--update"])
    let winget = YouTube.updater(
      for: URL(fileURLWithPath: "/x/Microsoft/WinGet/Links/yt-dlp.exe"))
    #expect(winget.program.lastPathComponent == "winget.exe")
  }

  @Test("配信を読むffmpegには、手元のファイルを読ませない")
  func ffmpegArguments() throws {
    let sound = try #require(URL(string: "https://a.googlevideo.com/x"))
    let arguments = BroadcastCapture.arguments(for: sound)
    let allowed = try #require(arguments.firstIndex(of: "-protocol_whitelist"))
    #expect(arguments[allowed + 1] == "https,tls,tcp,crypto")
    #expect(try #require(arguments.firstIndex(of: "-i")) > allowed)
  }
}
