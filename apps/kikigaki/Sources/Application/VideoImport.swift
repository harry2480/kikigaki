import Domain
import Foundation

/// URLから始めたこと。
public enum VideoStart: String, Sendable, Codable {
  /// 配信中なので、録音を始めた。
  case recording
  /// 終わった動画なので、裏で取り込みを始めた。
  case importing
}

/// 一番新しい、裏で進める取り込み。
public struct VideoImport: Equatable, Sendable {
  public enum State: Equatable, Sendable {
    case running
    case done(Talk.ID)
    case failed(String)
  }

  public let title: String
  public var state: State
  /// 前の起動で終わらなかったものを、続きから進めている。
  public var isResumed = false
}

// YouTubeの動画と配信。
extension KikigakiService {
  /// 最初から受け取れる、配信の始まりからの長さ(秒)。
  static let longestFromStart = 12.0 * 3_600

  /// 始める前に、題名や長さを調べる。何も取り込まない。
  public func findVideo(_ url: String) async throws -> Video {
    let link = try videoLink(url)
    try checkVideoToolIsReady()
    return try await parts.videoSite.find(link)
  }

  private func videoLink(_ url: String) throws -> VideoLink {
    guard let link = VideoLink(url) else {
      throw ServiceError.invalid("YouTubeの動画か配信のURLを入れてください")
    }
    return link
  }

  /// 配信中なら録音し、終わったものなら裏で取り込む。
  /// - Parameters:
  ///   - isFromStart: 配信中のとき、今からではなく最初から録音する。
  ///   - hasManyTalks: 取り込むとき、文字にした後で講演の区切りを探す。録音には使わない。
  ///   - isAgain: 取り込み済みの動画でも、もう一度取り込む。
  public func openVideo(
    _ url: String, _ info: TalkInfo, isFromStart: Bool = false, hasManyTalks: Bool = false,
    isAgain: Bool = false
  ) async throws -> VideoStart {
    let link = try videoLink(url)
    try checkVideoToolIsReady()
    try await checkCanPrepare()
    let video = try await parts.videoSite.find(link)
    let title = String(video.title.prefix(200))
    // 調べている間に、更新が始まっていることがある
    try checkVideoToolIsReady()
    let info = info.name.isEmpty ? TalkInfo(name: title, language: info.language) : info
    switch video.state {
    case .upcoming:
      throw ServiceError.invalid("まだ始まっていない配信です。始まってから、もう一度入れてください")
    case .live where isFromStart:
      let startedAt = video.startedAt ?? parts.now()
      let elapsed = max(0, parts.now().timeIntervalSince(startedAt))
      guard elapsed <= Self.longestFromStart else {
        throw ServiceError.invalid("始まってから12時間を超えた配信は、最初から受け取れません。「今から」を選んでください")
      }
      try checkFreeSpace(for: Int64(elapsed) * Int64(AudioPosition.sampleRate) * 2)
      guard try await parts.videoSite.canPlayFromStart(link) else {
        throw ServiceError.invalid("この配信は、最初から受け取れません。「今から」を選んでください")
      }
      try checkVideoToolIsReady()
      try await start(
        info, from: AudioSource(id: link.id, name: title, kind: .broadcastFromStart),
        broadcastStart: startedAt)
      return .recording
    case .live:
      try await start(info, from: AudioSource(id: link.id, name: title, kind: .broadcast))
      return .recording
    case .finished:
      // 調べている間に、ほかの準備や録音が始まっていることがある
      try await checkCanPrepare()
      try checkFreeSpace(for: 0)
      let endedAt = video.startedAt?.addingTimeInterval(video.seconds ?? 0) ?? parts.now()
      let request = ImportRequest(
        source: .video(link), name: info.name, language: info.language, firstEndedAt: endedAt,
        hasManyTalks: hasManyTalks, isAgain: isAgain)
      isPreparing = true
      do {
        try await checkIsNew(request)
        let pending = try await parts.imports.add(request)
        board.preparation = .init(step: .downloading, fraction: nil)
        let task = Task {
          await runInBackground(pending, isResumed: false)
          finishPreparing()
        }
        stopImport = { task.cancel() }
      } catch {
        finishPreparing()
        throw error
      }
      return .importing
    }
  }

  /// 受け取っている途中の動画をやめる。形を変え始めた後は、最後まで行う。
  public func cancelVideo() {
    if isReceivingVideo { stopImport?() }
  }

  var isReceivingVideo: Bool {
    [.waiting, .downloading].contains(board.preparation?.step)
  }
}
