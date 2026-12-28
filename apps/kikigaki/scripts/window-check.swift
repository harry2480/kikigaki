import AppKit

// 起動を待ち、KikigakiのウィンドウをCGWindowの階層で数える。
let bundleID = "io.github.harry2480.kikigaki"
let menuBarLayer = Int(CGWindowLevelForKey(.statusWindow))

func layers() -> [Int]? {
  guard
    let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
    let windows = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]]
  else { return nil }
  return windows.compactMap { window in
    guard window[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier else { return nil }
    return window[kCGWindowLayer as String] as? Int
  }
}

let deadline = Date().addingTimeInterval(30)
var found = layers()
while found?.contains(menuBarLayer) != true, Date() < deadline {
  Thread.sleep(forTimeInterval: 0.5)
  found = layers()
}
// 遅れて窓が開かないことも確かめる
Thread.sleep(forTimeInterval: 2)
found = layers()

print("ウィンドウの階層: \(found.map(String.init(describing:)) ?? "起動していません")")
guard let found, found.contains(menuBarLayer) else {
  print("メニューバーに表示されていません")
  exit(1)
}
guard !found.contains(0) else {
  print("専用の窓が開いています")
  exit(1)
}
