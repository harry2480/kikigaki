#if os(macOS)
  import AppKit
  import CoreAudio
  import Domain

  /// 音を扱っているアプリの一覧。
  enum AudioApps {
    private static let prefix = "app:"
    /// 音を出す前から選べるようにするアプリ。会議に入る前に選んでおける。
    private static let meetingApps = ["us.zoom.xos"]
    /// 音をmacOSの共有の部品が鳴らすため、アプリとしては録れない。
    private static let unsupported: Set = ["com.apple.Safari"]

    static func sources() -> [AudioSource] {
      let playing = AudioObjectID.system.list(kAudioHardwarePropertyProcessObjectList)
        .compactMap(bundle)
      let waiting = meetingApps.flatMap(NSRunningApplication.runningApplications)
        .compactMap { $0.bundleURL.flatMap(Bundle.init) }
      var names: [String: String] = [:]
      for bundle in playing + waiting {
        guard let id = bundle.bundleIdentifier, id != Bundle.main.bundleIdentifier,
          !unsupported.contains(id),
          // メニューバーだけの常駐アプリは、選ぶことがないので出さない
          NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .contains(where: { $0.activationPolicy == .regular })
        else { continue }
        names[id] = FileManager.default.displayName(atPath: bundle.bundlePath)
          .replacing(/\.app$/, with: "")
      }
      return names.map { AudioSource(id: prefix + $0.key, name: $0.value, kind: .app) }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// `source` のアプリの、音を扱っているプロセス。ブラウザのように、別のプロセスが鳴らすものも含む。
    static func processes(of source: AudioSource) -> Set<AudioObjectID> {
      Set(
        AudioObjectID.system.list(kAudioHardwarePropertyProcessObjectList).filter {
          bundle($0)?.bundleIdentifier.map { prefix + $0 } == source.id
        })
    }

    /// プロセスの実行ファイルを入れている、一番外側のアプリ。macOSの裏方のプロセスはnil。
    private static func bundle(_ process: AudioObjectID) -> Bundle? {
      guard let pid = process.value(kAudioProcessPropertyPID, pid_t(0)) else { return nil }
      var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
      let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
      guard length > 0 else { return nil }
      return appPath(String(decoding: buffer.prefix(Int(length)), as: UTF8.self))
        .flatMap(Bundle.init(path:))
    }

    static func appPath(_ executable: String) -> String? {
      guard !executable.hasPrefix("/System/Library/"),
        let end = executable.range(of: ".app/")?.lowerBound
      else { return nil }
      return executable[..<end] + ".app"
    }
  }
#endif
