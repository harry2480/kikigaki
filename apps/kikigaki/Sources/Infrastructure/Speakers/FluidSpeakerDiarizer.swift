#if os(macOS)
  import Domain
  import FluidAudio
  import Foundation

  /// FluidAudioとpyannote community-1による話者の判定。Macの中だけで動く。
  public struct FluidSpeakerDiarizer: SpeakerDiarizer {
    private let models: URL

    /// `model` は、取得したモデルを置いた `speaker-diarization` フォルダ。
    public init(model: URL) {
      models = model.deletingLastPathComponent()
      // モデルが無いか壊れていても、部品に取得や削除をさせない
      ModelHub.offlineMode = true
    }

    public func turns(
      in range: AudioRange, read: @escaping @Sendable (AudioRange) throws -> [Int16]
    ) async throws -> [SpeakerTurn] {
      // 部品の `prepareModels` は、読み込みに失敗するとモデルを消すので使わない
      let loaded: OfflineDiarizerModels
      do {
        loaded = try await OfflineDiarizerModels.load(from: models)
      } catch {
        throw SpeakerDiarizerError.unavailable("モデルを読み込めません: \(type(of: error))")
      }
      var config = OfflineDiarizerConfig.default
      // 結果は変わらず、使うメモリだけが減る
      config.segmentation.batchSize = 8
      let manager = OfflineDiarizerManager(config: config)
      manager.initialize(models: loaded)
      do {
        let result = try await manager.process(
          audioSource: RangeSource(range: range, read: read), audioLoadingSeconds: 0)
        return result.segments.compactMap { segment in
          let start = range.start.frames + Self.frames(segment.startTimeSeconds)
          let end = range.start.frames + Self.frames(segment.endTimeSeconds)
          return AudioRange(
            start: .init(frames: max(range.start.frames, start)),
            end: .init(frames: min(range.end.frames, end))
          ).map { SpeakerTurn(voice: segment.speakerId, range: $0) }
        }
      } catch OfflineDiarizationError.noSpeechDetected {
        return []
      } catch let error as CancellationError {
        throw error
      } catch {
        throw SpeakerDiarizerError.failed("\(type(of: error))")
      }
    }

    private static func frames(_ seconds: Float) -> Int64 {
      AudioPosition(seconds: Double(seconds)).frames
    }
  }

  /// 録音ファイルの一部を、部品が要る分だけ読んで渡す。
  private struct RangeSource: AudioSampleSource {
    let range: AudioRange
    let read: @Sendable (AudioRange) throws -> [Int16]

    var sampleCount: Int { Int(range.end.frames - range.start.frames) }

    func copySamples(
      into destination: UnsafeMutablePointer<Float>, offset: Int, count: Int
    ) throws {
      let start = range.start.frames + Int64(max(0, offset))
      let end = min(range.end.frames, start + Int64(max(0, count)))
      guard let part = AudioRange(start: .init(frames: start), end: .init(frames: end)) else {
        return
      }
      for (index, sample) in try read(part).enumerated() {
        destination[index] = Float(sample) / 32_768
      }
    }
  }
#endif
