#if os(macOS)
  import Testing

  @testable import Infrastructure

  @Suite("音を鳴らすアプリ")
  struct AudioAppsTests {
    @Test("中に入っている別のプロセスも、一番外側のアプリのものとみなす")
    func appPath() {
      #expect(
        AudioApps.appPath("/Applications/zoom.us.app/Contents/MacOS/zoom.us")
          == "/Applications/zoom.us.app")
      #expect(
        AudioApps.appPath(
          "/Applications/B.app/Contents/Frameworks/B.framework/Helpers/B Helper.app/Contents/MacOS/B"
        ) == "/Applications/B.app")
    }

    @Test("macOSの裏方と、アプリの形でないものは除く")
    func others() {
      #expect(
        AudioApps.appPath(
          "/System/Library/CoreServices/ControlCenter.app/Contents/MacOS/ControlCenter") == nil)
      #expect(AudioApps.appPath("/usr/bin/afplay") == nil)
    }
  }
#endif
