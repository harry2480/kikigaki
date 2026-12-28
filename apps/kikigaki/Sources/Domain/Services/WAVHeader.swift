import Foundation

/// 16kHz、16ビット、モノラルのWAVの先頭部分。
public enum WAVHeader {
  public static let size = 44
  public static let bytesPerFrame = 2
  /// 長さの欄の場所。
  public static let riffSizeOffset = 4
  public static let dataSizeOffset = 40

  public static func make(dataBytes: Int) -> Data {
    var data = Data()
    func append(_ text: String) { data.append(contentsOf: text.utf8) }
    func append(_ value: UInt32) { data.append(littleEndian(value)) }
    func append(_ value: UInt16) {
      withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }
    let rate = UInt32(AudioPosition.sampleRate)
    let sizes = sizes(dataBytes: dataBytes)
    append("RIFF")
    append(sizes.riff)
    append("WAVEfmt ")
    append(UInt32(16))
    append(UInt16(1))
    append(UInt16(1))
    append(rate)
    append(rate * UInt32(bytesPerFrame))
    append(UInt16(bytesPerFrame))
    append(UInt16(16))
    append("data")
    append(sizes.data)
    return data
  }

  /// ファイルの大きさから、正しい長さの欄を求める。途中で切れた標本は数えない。
  /// 先頭部分がそろっていなければnil。
  public static func dataBytes(fileSize: Int) -> Int? {
    guard fileSize >= size else { return nil }
    let bytes = fileSize - size
    return bytes - bytes % bytesPerFrame
  }

  public static func sizes(dataBytes: Int) -> (riff: UInt32, data: UInt32) {
    (UInt32(clamping: dataBytes + size - 8), UInt32(clamping: dataBytes))
  }

  public static func littleEndian(_ value: UInt32) -> Data {
    withUnsafeBytes(of: value.littleEndian) { Data($0) }
  }
}
