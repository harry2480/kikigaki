import Domain
import Foundation

/// 値を1つ守る箱。
public final class Locked<Value: Sendable>: @unchecked Sendable {
  // valueには必ずlockを通して触れる
  private let lock = NSLock()
  private var value: Value

  public init(_ value: Value) { self.value = value }

  public func withLock<Result>(_ body: (inout Value) throws -> Result) rethrows -> Result {
    lock.lock()
    defer { lock.unlock() }
    return try body(&value)
  }

  public var current: Value { withLock { $0 } }
}

public final class FakeCapture: AudioCapture {
  public static let builtIn = Microphone(id: "builtin", name: "内蔵マイク", isBuiltIn: true)
  public static let external = Microphone(id: "usb", name: "外付けマイク", isBuiltIn: false)

  private let continuation = Locked<AsyncStream<CaptureEvent>.Continuation?>(nil)
  public let startCount = Locked(0)
  public let stopCount = Locked(0)
  public let error = Locked<CaptureError?>(nil)

  public init() {}

  public func microphones() -> [Microphone] { [Self.builtIn, Self.external] }

  public func start(microphone: Microphone) async throws -> AsyncStream<CaptureEvent> {
    if let error = error.current { throw error }
    let (stream, continuation) = AsyncStream<CaptureEvent>.makeStream()
    self.continuation.withLock { $0 = continuation }
    startCount.withLock { $0 += 1 }
    return stream
  }

  public func stop() async {
    stopCount.withLock { $0 += 1 }
    continuation.withLock {
      $0?.finish()
      $0 = nil
    }
  }

  public func send(_ event: CaptureEvent) {
    _ = continuation.withLock { $0?.yield(event) }
  }
}

public final class FakeSleepPreventer: SleepPreventer {
  public let isActive = Locked(false)

  public init() {}

  public func begin() { isActive.withLock { $0 = true } }
  public func end() { isActive.withLock { $0 = false } }
}

/// 音を作る。
public enum Sound {
  /// 声の代わりに使う、はっきり聞こえる音。
  public static func voice(_ seconds: Double) -> [Int16] {
    (0..<Int(seconds * 16_000)).map { Int16(8_000 * sin(Double($0) * 0.1)) }
  }

  public static func silence(_ seconds: Double) -> [Int16] {
    Array(repeating: 0, count: Int(seconds * 16_000))
  }
}

/// 条件が成り立つまで待つ。成り立たなければfalse。
public func eventually(
  _ condition: @Sendable () async throws -> Bool
) async rethrows -> Bool {
  for _ in 0..<500 {
    if try await condition() { return true }
    try? await Task.sleep(for: .milliseconds(10))
  }
  return false
}
