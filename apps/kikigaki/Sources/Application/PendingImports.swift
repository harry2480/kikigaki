import Domain
import Foundation

/// きちんと終わらないまま、何度も始めた。
private struct StoppedRepeatedly: Error {}
/// 空きが足りない。記録と受け取ったものを残し、次の起動で続ける。
private struct OnHold: Error {}

// 取り込みを段階ごとに進める。記録を残すので、アプリを終えても次の起動で続きから進められる。
extension KikigakiService {
  typealias ProgressHandler = @Sendable (PreparationProgress) -> Void

  /// 前の起動で終わらなかった取り込みを、裏で続きから進める。
  func resumeImports(_ imports: [PendingImport]) async {
    for pending in imports {
      if case .video(let link) = pending.request.source, !activeVideos.insert(link).inserted {
        // 保留した後に同じ動画を入れ直していた。先の1つだけを続ける
        try? await parts.imports.remove(pending.id)
        continue
      }
      parts.log.record("取り込みを続きから始める")
      startInBackground(pending, isResumed: true)
    }
  }

  /// 待っている画面が無い取り込みを始め、進み具合と結果を講演の一覧に出す。
  /// 動画なら、先に `activeVideos` に入れておく。
  func startInBackground(_ pending: PendingImport, isResumed: Bool) {
    // 終えている途中なら始めない。記録は残るので、次の起動で続ける
    guard !isEnding else { return }
    let request = pending.request
    // すでに受け取ったものは、やめられない。変えた音だけが残ると、別の録音に見える
    let needsDownload = if case .video = request.source { pending.audio == nil } else { false }
    if needsDownload { receiving.append(pending.id) }
    board.addImport(
      .init(
        id: pending.id, title: request.name.isEmpty ? "音声ファイル" : request.name,
        source: request.source, isResumed: isResumed,
        state: .running(.init(step: needsDownload ? .queued : .received, fraction: nil))))
    backgroundImports[pending.id] = Task { await runInBackground(pending) }
  }

  private func runInBackground(_ pending: PendingImport) async {
    let (id, board) = (pending.id, board)
    do {
      let talk = try await runImport(pending, isInBackground: true) {
        board.setImport(id, .running($0))
      }
      board.setImport(id, .done(talk.id))
    } catch  where Task.isCancelled {
      board.removeImport(id)
    } catch {
      parts.log.record("取り込めない: \(describeWithoutContent(error))")
      board.setImport(id, .failed(Self.problem(error)))
    }
    receiving.removeAll { $0 == id }
    if case .video(let link) = pending.request.source { activeVideos.remove(link) }
    backgroundImports[id] = nil
  }

  private static func problem(_ error: any Error) -> String {
    switch error {
    case is AudioImportError: "音を読み取れませんでした"
    case let error as KnownSourceError:
      "「\(error.source.name)」と同じ音声なので、取り込みませんでした。取り込むときは、もう一度入れて「それでも取り込む」を選んでください"
    case is OnHold:
      "空き容量が5GB未満になるため、保留しています。空けてからKikigakiを起動し直すと、続きから始めます"
    case is StoppedRepeatedly: "途中で何度も止まったため、やめました。もう一度入れてください"
    case is VideoSiteError: "音を受け取れませんでした。同じURLをもう一度入れると、受け取った所から続けます"
    default: "もう一度入れてください"
    }
  }

  /// 終わっていない段階から進める。アプリの終了で止まったときだけ、記録と受け取ったものを残す。
  /// ほかの音声を準備していれば、終わるのを待つ。`isInBackground` で空きが足りなければ、保留する。
  func runImport(
    _ pending: PendingImport, isInBackground: Bool = false,
    onProgress: @escaping ProgressHandler
  ) async throws -> Talk {
    do {
      let talk = try await finish(pending, isInBackground: isInBackground, onProgress)
      discardReceived(pending)
      announce(talk)
      parts.log.record("音声を取り込み: 講演\(talk.id)")
      return talk
    } catch {
      if isEnding || error is OnHold { throw error }
      let imports = parts.imports
      // やめたときも、記録は必ず消す
      await Task { try? await imports.remove(pending.id) }.value
      // 受け取りに失敗したときは、同じURLを入れ直せば続きから受け取れるように残す
      // 同じ音と分かった動画も、それでも取り込むときに受け取り直さずに済むように残す
      let isVideo = if case .video = pending.request.source { true } else { false }
      let isKept = error is VideoSiteError || (isVideo && error is KnownSourceError)
      if Task.isCancelled || !isKept { discardReceived(pending) }
      throw error
    }
  }

  private func finish(
    _ pending: PendingImport, isInBackground: Bool, _ onProgress: @escaping ProgressHandler
  ) async throws -> Talk {
    guard pending.attempts < PendingImport.attemptLimit else { throw StoppedRepeatedly() }
    let parts = parts
    var uploads: [URL] = []
    if pending.audio == nil {
      try await checkIsNew(pending.request)
      uploads = try await received(pending, onProgress)
    }
    try await waitToPrepare(onProgress)
    defer { isPreparing = false }
    if isInBackground, (try? checkFreeSpace(for: 0)) == nil { throw OnHold() }
    // 落ちる原因になりうるのはここから。1つずつなので、ほかの取り込みの回数は増えない
    try await parts.imports.begin(pending.id)
    let audio: StoredAudioFile
    if let converted = pending.audio {
      audio = converted
    } else {
      let uploads = uploads
      audio = try await Self.inBackground {
        let file = try parts.importer.adopt(
          uploads, firstEndedAt: pending.request.firstEndedAt, now: parts.now()
        ) { onProgress(.init(step: .converting, fraction: $0)) }
        // ここで取り消されると、音だけが残って別の録音に見えるので、必ず書く
        try await Task.detached { try await parts.imports.setAudio(file, id: pending.id) }.value
        return file
      }
    }
    let key = try await checkIsNew(audio, pending.request)
    return try await Self.inBackground {
      let ranges = try await Self.cut(
        audio.name, from: .zero, to: audio.length, parts, onProgress: onProgress)
      return try await parts.imports.complete(
        pending.id, ranges: ranges, keys: pending.request.keys + [key], at: parts.now())
    }
  }

  /// ほかの音声の形を変え終えるまで待ち、`isPreparing` にする。
  private func waitToPrepare(_ onProgress: ProgressHandler) async throws {
    if isPreparing { onProgress(.init(step: .received, fraction: nil)) }
    while isPreparing { try await Task.sleep(for: .milliseconds(200)) }
    try Task.checkCancellation()
    isPreparing = true
    // ここからは、やめられない
    onProgress(.init(step: .converting, fraction: nil))
  }

  private func received(
    _ pending: PendingImport, _ onProgress: @escaping ProgressHandler
  ) async throws -> [URL] {
    switch pending.request.source {
    case .files(let names): return names.map(parts.importer.upload(named:))
    case .video(let link):
      defer { receiving.removeAll { $0 == pending.id } }
      while receiving.prefix(Self.downloadLimit).contains(pending.id) == false {
        try await Task.sleep(for: .milliseconds(200))
      }
      guard (try? checkFreeSpace(for: 0)) != nil else { throw OnHold() }
      let file = try await download(link, onProgress)
      onProgress(.init(step: .received, fraction: nil))
      return [file]
    }
  }

  /// インターネットにつながっていない間は、つながるまで待つ。
  private func download(
    _ link: VideoLink, _ onProgress: @escaping ProgressHandler
  ) async throws -> URL {
    let network = parts.network
    while true {
      while !network.isOnline() {
        onProgress(.init(step: .waiting, fraction: nil))
        try await Task.sleep(for: .seconds(1))
      }
      onProgress(.init(step: .downloading, fraction: nil))
      do {
        return try await parts.videoSite.download(link) {
          onProgress(.init(step: .downloading, fraction: $0))
        }
      } catch  where !Task.isCancelled && !network.isOnline() {
        continue
      }
    }
  }

  private func discardReceived(_ pending: PendingImport) {
    switch pending.request.source {
    case .files(let names): names.map(parts.importer.upload(named:)).forEach(discardUpload)
    case .video(let link):
      // ほかの動画の途中と、入れ直せば続けられるものは残す
      let failed = board.imports.compactMap { item in
        if case .video(let other) = item.source, case .failed = item.state { other } else { nil }
      }
      parts.videoSite.discardDownloads(
        except: activeVideos.union(failed).filter { $0 != link }.sorted { $0.id < $1.id })
    }
  }

  /// 時間のかかる処理を、ほかの要求を待たせずに行う。取り消しは伝える。
  private static func inBackground<T: Sendable>(
    _ work: @escaping @Sendable () async throws -> T
  ) async throws -> T {
    let task = Task.detached(priority: .utility, operation: work)
    return try await withTaskCancellationHandler {
      try await task.value
    } onCancel: {
      task.cancel()
    }
  }
}

extension KikigakiService {
  /// 前の起動で残ったもののうち、続きに使わないものを消す。
  func discardLeftovers(except imports: [PendingImport]) {
    var (names, links): (Set<String>, [VideoLink]) = ([], [])
    for pending in imports {
      switch pending.request.source {
      case .files(let files): names.formUnion(files)
      case .video(let link): links.append(link)
      }
    }
    parts.importer.discardUploads(except: names)
    parts.videoSite.discardDownloads(except: links)
  }
}
