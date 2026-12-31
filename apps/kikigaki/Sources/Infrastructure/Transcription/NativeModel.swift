#if os(macOS) || os(Windows)
  import CTranscribe
  import Domain
  import Foundation

  /// transcribe.cppのモデル。使い終わると自動で解放される。
  final class NativeModel: @unchecked Sendable {
    // 使う側が、1つの直列の待ち行列の上だけで触れる
    let pointer: OpaquePointer

    init(path: String) throws {
      // 部品のログには文章が含まれうるため、出さない
      _ = Self.silenceLogs
      _ = Self.loadBackends
      guard FileManager.default.fileExists(atPath: path) else {
        throw TranscriberError.unavailable(
          "モデルがありません: \(URL(fileURLWithPath: path).lastPathComponent)")
      }
      var params = transcribe_model_load_params()
      transcribe_model_load_params_init(&params)
      var model: OpaquePointer?
      let status = transcribe_model_load_file(path, &params, &model)
      guard status == TRANSCRIBE_OK, let model else {
        throw TranscriberError.unavailable("モデルを読み込めません: \(describe(status))")
      }
      pointer = model
    }

    deinit { transcribe_model_free(pointer) }

    private static let silenceLogs: Void = transcribe_log_set({ _, _, _ in }, nil)
    /// Windowsの部品は、CPU用とGPU用の計算が別のファイルに分かれている。Macでは何もしない。
    private static let loadBackends: Void = { _ = transcribe_init_backends_default() }()
  }

  func describe(_ status: transcribe_status) -> String {
    String(cString: transcribe_status_string(Int32(status.rawValue)))
  }

  func floats(_ samples: [Int16]) -> [Float] { samples.map { Float($0) / 32_768 } }
#endif
