#if os(Windows)
  import CWindows
  import Domain
  import Foundation
  import TestSupport
  import Testing

  @testable import Infrastructure

  @Suite("Windowsの部品")
  struct WindowsTests {
    /// 渡された引数、標準入力、環境変数をそのまま返すプログラム。PythonはCIの機械に入っている。
    private func echo(
      _ arguments: [String], input: String = "", environment: [String: String] = [:]
    ) async throws -> [String: Any] {
      let python = try #require(ExecutableFinder.find(["C:/none/python.exe"]))
      let directory = try TemporaryDirectory()
      let script = directory.url.appendingPathComponent("echo.py")
      try Data(
        """
        import json, os, sys
        body = sys.stdin.buffer.read().decode("utf-8")
        print(json.dumps({"arguments": sys.argv[1:], "input": body, "names": list(os.environ)}))
        """.utf8
      ).write(to: script)
      let result = try await ProcessRunner.run(
        python, arguments: [script.path] + arguments, input: Data(input.utf8),
        environment: ExecutableFinder.environment(
          from: ProcessInfo.processInfo.environment.merging(environment) { $1 }),
        directory: directory.url, timeout: 60)
      #expect(result.exitCode == 0)
      return try #require(
        try JSONSerialization.jsonObject(with: result.output) as? [String: Any])
    }

    @Test("出力は、終わるのを待たずに届く")
    func partialOutput() async throws {
      let python = try #require(ExecutableFinder.find(["C:/none/python.exe"]))
      let directory = try TemporaryDirectory()
      let script = directory.url.appendingPathComponent("slow.py")
      try Data(
        "import time\nprint('a', flush=True)\ntime.sleep(2)\nprint('b', flush=True)\n".utf8
      ).write(to: script)
      let parts = Locked<[Data]>([])
      let result = try await ProcessRunner.run(
        python, arguments: [script.path], environment: ExecutableFinder.environment(),
        directory: directory.url, timeout: 60,
        onOutput: { data in parts.withLock { $0.append(data) } })
      #expect(result.exitCode == 0)
      #expect(parts.current.count >= 2)
      #expect(parts.current.reduce(Data(), +) == result.output)
    }

    @Test("道具を使えなくする指定も、引用符や改行を含む引数も、そのまま渡る")
    func arguments() async throws {
      let arguments = ClaudeCLI.arguments(
        for: .init(
          model: .haiku, instructions: "1行目\n\"引用\" \\ 100% \\\"", input: "",
          schema: #"{"type":"object"}"#, timeout: 1))
      let passed = try #require(try await echo(arguments)["arguments"] as? [String])
      #expect(passed == arguments)
    }

    @Test("消えてしまう空の引数があれば、起動しない")
    func emptyArgument() async throws {
      await #expect(throws: CocoaError.self) { _ = try await echo(["--tools", ""]) }
    }

    @Test("文章は標準入力で渡り、Claudeの設定は大文字小文字によらず渡らない")
    func inputAndEnvironment() async throws {
      let result = try await echo(
        [], input: "本文", environment: ["Anthropic_Api_Key": "secret", "KEEP": "yes"])
      #expect(result["input"] as? String == "本文")
      let names = try #require(result["names"] as? [String])
      #expect(names.contains("KEEP") && names.contains("PATH"))
      #expect(!names.contains { $0.hasPrefix("ANTHROPIC") })
    }

    @Test("時間切れになったプログラムを終わらせる")
    func timeout() async throws {
      let python = try #require(ExecutableFinder.find(["C:/none/python.exe"]))
      let result = try await ProcessRunner.run(
        python, arguments: ["-c", "import time; time.sleep(60)"],
        environment: ExecutableFinder.environment(),
        directory: FileManager.default.temporaryDirectory, timeout: 1)
      #expect(result.isTimedOut)
    }

    @Test("ごみ箱に入れると、元の場所から無くなる")
    func recycles() throws {
      let directory = try TemporaryDirectory()
      let url = directory.url.appendingPathComponent("消す音声.txt")
      try Data("a".utf8).write(to: url)
      try TrashDiscarder.trash(url)
      #expect(!FileManager.default.fileExists(atPath: url.path))
      #expect(throws: (any Error).self) { try TrashDiscarder.trash(url) }
    }

    @Test("PCの中の音を、録音元としていつも選べる。無いマイクは開けない")
    func sources() async throws {
      let capture = WindowsCapture()
      #expect(capture.sources().last?.kind == .system)
      await #expect(throws: CaptureError.self) {
        _ = try await capture.start(
          source: AudioSource(id: "none", name: "無いマイク", kind: .microphone))
      }
      await capture.stop()
    }

    @Test("空き容量、電源、通信、眠りの防止、APIキーの置き場を、落ちずに読める")
    func system() throws {
      let status = WindowsStatus(folder: FileManager.default.temporaryDirectory)
      #expect(try status.freeBytes() > 0)
      _ = status.power()
      #expect(WindowsNetworkStatus().isOnline())
      let preventer = WindowsSleepPreventer()
      preventer.begin()
      preventer.end()
      #expect(kk_credential("kikigaki-test-none") == nil)
    }
  }
#endif
