import Application
import Domain
import Hummingbird

/// 失敗を、画面にそのまま出せる日本語にする。
struct ErrorMiddleware: RouterMiddleware {
  func handle(
    _ request: Request, context: AppContext,
    next: (Request, AppContext) async throws -> Response
  ) async throws -> Response {
    do {
      return try await next(request, context)
    } catch let error as RecorderError {
      switch error {
      case .notAllowed(let command, let state):
        return try errorResponse(.conflict, "\(state.label)なので「\(command.label)」はできません")
      case .markNotFound:
        return try errorResponse(
          .conflict, "押した位置で区切れませんでした。録音は続いています。もう一度「次の講演」を押してください")
      }
    } catch let error as ServiceError {
      return try Self.response(error)
    } catch let error as KnownSourceError {
      struct Answer: Encodable {
        let message: String
        let known: KnownSourceResponse
      }
      return try json(
        Answer(message: "取り込み済みの音声です", known: .init(error.source)), status: .conflict)
    } catch let error as CaptureError {
      return try errorResponse(.serviceUnavailable, Self.message(error))
    } catch let error as AudioImportError {
      return try errorResponse(.unprocessableContent, Self.message(error))
    } catch let error as VideoSiteError {
      return try errorResponse(.serviceUnavailable, Self.message(error))
    } catch let error as RepositoryError {
      switch error {
      case .notFound: return try errorResponse(.notFound, "見つかりません")
      case .notAllowed: return try errorResponse(.conflict, "今の状態ではできません")
      case .editedElsewhere:
        return try errorResponse(.conflict, "この文は、ほかの画面で直されています")
      case .originalAlreadySaved, .corrupted:
        return try errorResponse(.internalServerError, "記録を読み書きできません")
      }
    } catch let error as any HTTPResponseError {
      return try errorResponse(
        error.status, error.status == .notFound ? "見つかりません" : "要求の形が正しくありません")
    } catch {
      return try errorResponse(.internalServerError, "処理に失敗しました")
    }
  }

  private static func response(_ error: ServiceError) throws -> Response {
    switch error {
    case .notEnoughSpace:
      try errorResponse(.conflict, "空き容量が5GB未満なので録音を始められません")
    case .sourceNotFound: try errorResponse(.conflict, "選んだ録音元が見つかりません")
    case .invalid(let message): try errorResponse(.badRequest, message)
    case .busy(let message): try errorResponse(.conflict, message)
    case .tailscaleUserUnknown:
      try errorResponse(.serviceUnavailable, "Tailscaleの利用者を確かめられません。ログインしてください")
    }
  }

  private static func message(_ error: VideoSiteError) -> String {
    switch error {
    case .notInstalled(let program): "\(HostComputer.name)に\(program)を入れると使えます"
    case .unavailable:
      "動画を開けません。URLと、公開されているかを確かめてください。開けるはずの動画なら、「yt-dlpを更新」を押してください"
    case .notUpdated: "yt-dlpを更新できませんでした"
    }
  }

  private static func message(_ error: AudioImportError) -> String {
    switch error {
    case .unreadable: "音を読み取れないファイルです。音の入っていない動画も取り込めません"
    case .needsConverter:
      "そのままでは読めないファイルです。音の入った動画や音声なら、\(HostComputer.name)にffmpegを入れると読めます"
    case .tooLong: "音声が長すぎます。分けてから取り込んでください"
    case .inFile(let number, let reason): "上から\(number)つ目のファイル: \(message(reason))"
    }
  }

  private static func message(_ error: CaptureError) -> String {
    switch error {
    case .permissionDenied:
      #if os(Windows)
        "マイクが許可されていません。設定の「プライバシーとセキュリティ」の「マイク」で、デスクトップアプリに許可してください"
      #else
        "マイクが許可されていません。システム設定の「プライバシーとセキュリティ」で許可してください"
      #endif
    case .sourceNotFound: "選んだ録音元が見つかりません"
    case .failed: "音の取り込みを始められません"
    }
  }
}
