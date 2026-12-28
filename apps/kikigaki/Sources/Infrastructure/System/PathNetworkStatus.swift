#if os(macOS)
  import Domain
  import Foundation
  import Network

  /// 通信できるかを、macOSの知らせで覚えておく。
  public final class PathNetworkStatus: NetworkStatus, @unchecked Sendable {
    // onlineには必ずlockを通して触れる
    private let lock = NSLock()
    private var online = true
    private let monitor = NWPathMonitor()

    public init() {
      monitor.pathUpdateHandler = { [weak self] path in
        guard let self else { return }
        lock.withLock { self.online = path.status != .unsatisfied }
      }
      monitor.start(queue: DispatchQueue(label: "kikigaki.network", qos: .utility))
    }

    deinit { monitor.cancel() }

    public func isOnline() -> Bool { lock.withLock { online } }
  }
#endif
