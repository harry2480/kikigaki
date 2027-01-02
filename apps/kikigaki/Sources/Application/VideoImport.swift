import Domain
import Foundation

/// URLから始めたこと。
public enum VideoStart: String, Sendable, Codable {
  /// 配信中なので、録音を始めた。
  case recording
  /// 終わった動画なので、裏で取り込みを始めた。
  case importing
}

/// 裏で進める取り込み。YouTubeの動画と、前の起動で終わらなかったもの。
public struct BackgroundImport: Identifiable, Equatable, Sendable {
  public enum State: Equatable, Sendable {
    case running(PreparationProgress)
    case done(Talk.ID)
    case failed(String)
  }

  public let id: PendingImport.ID
  public let title: String
  let source: ImportRequest.Source
  /// 前の起動で終わらなかったものを、続きから進めている。
  public let isResumed: Bool
  public internal(set) var state: State

  /// 受け取り終えていないので、やめられる。
  var isReceiving: Bool {
    guard case .running(let progress) = state else { return false }
    return [.queued, .waiting, .downloading].contains(progress.step)
  }
}

// YouTubeの動画と配信。
extension KikigakiService {
  /// 最初から受け取れる、配信の始まりからの長さ(秒)。
  static let longestFromStart = 12.0 * 3_600
  /// 同時に受け取る動画の数。多いと、YouTubeに断られやすくなる。
  static let downloadLimit = 3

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
    try await checkIsNotRecording()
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
      // 調べている間に、録音や更新が始まっていることがある
      try await checkIsNotRecording()
      try checkVideoToolIsReady()
      try checkFreeSpace(for: 0)
      let endedAt = video.startedAt?.addingTimeInterval(video.seconds ?? 0) ?? parts.now()
      let request = ImportRequest(
        source: .video(link), name: info.name, language: info.language, firstEndedAt: endedAt,
        hasManyTalks: hasManyTalks, isAgain: isAgain)
      // 同じ動画は同じ場所に受け取るので、2つが同時に書かないようにする
      guard activeVideos.insert(link).inserted else {
        throw ServiceError.busy("この動画は、今取り込んでいます")
      }
      do {
        try await checkIsNew(request)
        startInBackground(try await parts.imports.add(request), isResumed: false)
      } catch {
        activeVideos.remove(link)
        throw error
      }
      return .importing
    }
  }

  /// 受け取っている途中の動画をやめる。受け取り終えた後は、最後まで行う。失敗していれば、知らせを閉じる。
  public func cancelVideo(_ id: PendingImport.ID) {
    guard let item = board.imports.first(where: { $0.id == id }) else { return }
    if item.isReceiving { backgroundImports[id]?.cancel() }
    if case .failed = item.state { board.removeImport(id) }
  }
}
