import Domain

/// YouTubeから受け取るプログラムの、今の様子。
public struct VideoTool: Equatable, Sendable {
  /// 入っていなければnil。
  public let version: String?
  public let isUpdating: Bool
  /// 直前の更新ができなかった理由。
  public let problem: String?
}

// YouTubeから受け取るプログラムの更新。
extension KikigakiService {
  public func videoTool() async -> VideoTool {
    // 入れ替えている途中は、動かせないことがある
    let version = isUpdatingVideoTool ? nil : try? await parts.videoSite.version()
    return .init(
      version: version, isUpdating: isUpdatingVideoTool, problem: videoToolProblem)
  }

  /// 裏で新しい版にする。数分かかることがあるため、終わるのを待たない。
  public func updateVideoTool() async throws {
    guard await recorder.snapshot().state == .stopped else {
      throw ServiceError.busy("録音中は更新できません。録音を止めてから、もう一度押してください")
    }
    guard !isPreparing, !isImporting, activeVideos.isEmpty else {
      throw ServiceError.busy("取り込みの途中です。終わってから、もう一度押してください")
    }
    guard !isUpdatingVideoTool else { return }
    isUpdatingVideoTool = true
    videoToolProblem = nil
    Task { await self.runVideoToolUpdate() }
  }

  private func runVideoToolUpdate() async {
    defer { isUpdatingVideoTool = false }
    do {
      try await parts.videoSite.update()
      parts.log.record("yt-dlpを更新")
    } catch {
      parts.log.record("yt-dlpを更新できない: \(describeWithoutContent(error))")
      videoToolProblem =
        if case VideoSiteError.notUpdated(let command) = error {
          "更新できませんでした。ネットワークを確かめるか、ターミナルで「\(command)」を実行してください"
        } else {
          "更新できませんでした"
        }
    }
  }

  func checkVideoToolIsReady() throws {
    guard !isUpdatingVideoTool else {
      throw ServiceError.busy("yt-dlpを更新しています。終わってから、もう一度始めてください")
    }
  }
}
