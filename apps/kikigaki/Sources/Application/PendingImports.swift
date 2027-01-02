import Domain
import Foundation

/// きちんと終わらないまま、何度も始めた。
private struct StoppedRepeatedly: Error {}

// 取り込みを段階ごとに進める。記録を残すので、アプリを終えても次の起動で続きから進められる。
extension KikigakiService {
  /// 前の起動で終わらなかった取り込みを、裏で1つずつ続きから進める。
  func resumeImports(_ rest: [PendingImport]) {
    guard !isEnding, let next = rest.first else { return finishPreparing() }
    isPreparing = true
    parts.log.record("取り込みを続きから始める")
    let task = Task {
      await runInBackground(next, isResumed: true)
      resumeImports(Array(rest.dropFirst()))
    }
    stopImport = { task.cancel() }
  }

  /// 待っている画面が無い取り込みを進め、結果を講演の一覧に出す。
  func runInBackground(_ pending: PendingImport, isResumed: Bool) async {
    let name = pending.request.name
    board.video = .init(
      title: name.isEmpty ? "音声ファイル" : name, state: .running, isResumed: isResumed)
    do {
      try checkFreeSpace(for: 0)
    } catch {
      board.video?.state = .failed(
        "空き容量が5GB未満になるため、保留しています。空けてからKikigakiを起動し直すと、続きから始めます")
      return
    }
    do {
      board.video?.state = .done(try await runImport(pending).id)
    } catch  where Task.isCancelled {
      board.video = nil
    } catch {
      parts.log.record("取り込めない: \(describeWithoutContent(error))")
      board.video?.state = .failed(Self.problem(error))
    }
  }

  private static func problem(_ error: any Error) -> String {
    switch error {
    case is AudioImportError: "音を読み取れませんでした"
    case let error as KnownSourceError:
      "「\(error.source.name)」と同じ音声なので、取り込みませんでした。取り込むときは、もう一度入れて「それでも取り込む」を選んでください"
    case is StoppedRepeatedly: "途中で何度も止まったため、やめました。もう一度入れてください"
    case is VideoSiteError: "音を受け取れませんでした。同じURLをもう一度入れると、受け取った所から続けます"
    default: "もう一度入れてください"
    }
  }

  /// 終わっていない段階から進める。アプリの終了で止まったときだけ、記録と受け取ったものを残す。
  func runImport(_ pending: PendingImport) async throws -> Talk {
    do {
      let talk = try await finish(pending)
      discardReceived(pending)
      announce(talk)
      parts.log.record("音声を取り込み: 講演\(talk.id)")
      return talk
    } catch {
      if isEnding { throw error }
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

  private func finish(_ pending: PendingImport) async throws -> Talk {
    guard pending.attempts < PendingImport.attemptLimit else { throw StoppedRepeatedly() }
    let (parts, board) = (parts, board)
    try await parts.imports.begin(pending.id)
    if pending.audio == nil { try await checkIsNew(pending.request) }
    let audio: StoredAudioFile
    if let converted = pending.audio {
      audio = converted
    } else {
      let uploads = try await received(pending.request.source)
      audio = try await Self.inBackground {
        let file = try parts.importer.adopt(
          uploads, firstEndedAt: pending.request.firstEndedAt, now: parts.now()
        ) { board.preparation = .init(step: .converting, fraction: $0) }
        // ここで取り消されると、音だけが残って別の録音に見えるので、必ず書く
        try await Task.detached { try await parts.imports.setAudio(file, id: pending.id) }.value
        return file
      }
    }
    let key = try await checkIsNew(audio, pending.request)
    return try await Self.inBackground {
      let ranges = try await Self.cut(audio.name, from: .zero, to: audio.length, parts, board)
      return try await parts.imports.complete(
        pending.id, ranges: ranges, keys: pending.request.keys + [key], at: parts.now())
    }
  }

  private func received(_ source: ImportRequest.Source) async throws -> [URL] {
    switch source {
    case .files(let names): return names.map(parts.importer.upload(named:))
    case .video(let link): return [try await download(link)]
    }
  }

  /// インターネットにつながっていない間は、つながるまで待つ。
  private func download(_ link: VideoLink) async throws -> URL {
    let (board, network) = (board, parts.network)
    while true {
      while !network.isOnline() {
        board.preparation = .init(step: .waiting, fraction: nil)
        try await Task.sleep(for: .seconds(1))
      }
      board.preparation = .init(step: .downloading, fraction: nil)
      do {
        return try await parts.videoSite.download(link) {
          board.preparation = .init(step: .downloading, fraction: $0)
        }
      } catch  where !Task.isCancelled && !network.isOnline() {
        continue
      }
    }
  }

  private func discardReceived(_ pending: PendingImport) {
    switch pending.request.source {
    case .files(let names): names.map(parts.importer.upload(named:)).forEach(discardUpload)
    case .video: parts.videoSite.discardDownloads(except: [])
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
