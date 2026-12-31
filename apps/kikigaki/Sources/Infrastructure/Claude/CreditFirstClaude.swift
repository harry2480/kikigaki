import Domain
import Foundation

#if os(Windows)
  import CWindows
#endif

/// 月次のAPIクレジットを先に使い、使えなければサブスクで呼び直す。
///
/// キーが無ければ、いつもサブスクで呼ぶ。
public actor CreditFirstClaude: LanguageModel {
  public enum CreditStatus: Equatable, Sendable {
    /// キーが置かれていない。
    case noKey
    case ready
    /// クレジット切れか、使う量の上限。
    case exhausted
    /// キーが間違っているか、止められている。
    case rejected
    /// 返事が時間内に来なかった。
    case slow
  }

  private let cli: ClaudeCLI
  private let findKey: @Sendable () async -> String?
  private let now: @Sendable () -> Date
  private var problem: CreditStatus?
  private var retryAt = Date.distantPast

  public init() {
    self.init(cli: ClaudeCLI(), findKey: { await APIKeychain.find() })
  }

  init(
    cli: ClaudeCLI, findKey: @escaping @Sendable () async -> String?,
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.cli = cli
    self.findKey = findKey
    self.now = now
  }

  public func respond(to request: LanguageModelRequest) async throws -> String {
    guard now() >= retryAt, let key = await findKey() else {
      return try await cli.respond(to: request)
    }
    do {
      let response = try await cli.respond(to: request, apiKey: key)
      problem = nil
      return response
    } catch let error as LanguageModelError {
      switch error {
      case .usageLimit: rest(.exhausted)
      case .notLoggedIn: rest(.rejected)
      case .timedOut:
        // 続けて呼ぶと待ち時間が倍になる。やり直しのときにサブスクで呼ぶ
        rest(.slow)
        throw error
      // 通信切れは、サブスクで呼んでも同じ
      case .offline: throw error
      case .failed: break
      }
      return try await cli.respond(to: request)
    }
  }

  /// 点検の画面に出す状態。
  public func creditStatus() async -> CreditStatus {
    guard await findKey() != nil else { return .noKey }
    return problem ?? .ready
  }

  /// しばらくサブスクだけで呼ぶ。クレジットが戻ったことは、また試して知る。
  private func rest(_ status: CreditStatus) {
    problem = status
    retryAt = now().addingTimeInterval(RetryPolicy.usageLimitDelay)
  }
}

/// 利用者が自分で入れたAPIキー。macOSではキーチェーン、Windowsでは資格情報マネージャーに置く。
enum APIKeychain {
  static let service = "kikigaki-anthropic-api-key"

  #if os(Windows)
    static func find() async -> String? {
      guard let text = kk_credential(service) else { return nil }
      defer { kk_free(text) }
      let key = String(cString: text).trimmingCharacters(in: .whitespacesAndNewlines)
      return key.isEmpty ? nil : key
    }
  #else
    /// `security` を通して読む。アプリから直接読むと、組み立て直すたびに許可を求められる。
    static func find() async -> String? {
      let result = try? await ProcessRunner.run(
        URL(fileURLWithPath: "/usr/bin/security"),
        arguments: ["find-generic-password", "-s", service, "-w"],
        environment: ExecutableFinder.environment(),
        directory: FileManager.default.temporaryDirectory, timeout: 5)
      guard let result, !result.isTimedOut, result.exitCode == 0 else { return nil }
      let key = String(decoding: result.output, as: UTF8.self)
        .trimmingCharacters(in: .whitespacesAndNewlines)
      return key.isEmpty ? nil : key
    }
  #endif
}
