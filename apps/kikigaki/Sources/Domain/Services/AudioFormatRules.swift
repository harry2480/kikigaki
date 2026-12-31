import Foundation

/// 音声ファイルの形式を、名前ではなく中身の初めの部分で見分ける規則。
public enum AudioFormatRules {
  /// 見分けるのに要る長さ。
  public static let headBytes = 36

  /// macOSが、失敗を知らせずに途中までしか読まない形式か。Opus以外のOggで起きる。
  public static func isCutShortByMac(head: Data) -> Bool {
    let head = [UInt8](head.prefix(headBytes))
    return head.starts(with: "OggS".utf8) && !head.dropFirst(28).starts(with: "OpusHead".utf8)
  }

  /// 中身に合う拡張子。分からなければnil。
  ///
  /// 拡張子が中身と違うと、macOSは読めないことがある。
  public static func fileExtension(head: Data) -> String? {
    let head = [UInt8](head.prefix(headBytes))
    func has(_ text: String, at offset: Int = 0) -> Bool {
      head.dropFirst(offset).starts(with: text.utf8)
    }
    if has("ftyp", at: 4) { return "mp4" }
    if has("WAVE", at: 8), has("RIFF") || has("RF64") { return "wav" }
    if has("AIFF", at: 8) || has("AIFC", at: 8), has("FORM") { return "aiff" }
    if has("fLaC") { return "flac" }
    if has("caff") { return "caf" }
    if has("OggS") { return "ogg" }
    if has("#!AMR") { return "amr" }
    // ID3の札はMP3のほかにも付くので、ここでは決めない
    guard head.count >= 2, head[0] == 0xFF else { return nil }
    // 同期の印の後の2ビットが0ならAAC、ほかはMP3の仲間
    if head[1] & 0xF6 == 0xF0 { return "aac" }
    return head[1] & 0xE0 == 0xE0 ? "mp3" : nil
  }
}
