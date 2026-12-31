import Domain
import Foundation
import Testing

@Test(
  "形式を、名前ではなく中身で見分ける",
  arguments: [
    ("\0\0\0\u{20}ftypM4A ", "mp4"), ("RIFF....WAVE", "wav"), ("RIFF....AVI ", nil),
    ("FORM....AIFF", "aiff"), ("fLaC........", "flac"), ("caff........", "caf"),
    ("OggS........", "ogg"), ("#!AMR\n......", "amr"), ("ID3.........", nil), ("こんにちは", nil),
    ("", nil), ("RIFF", nil),
  ] as [(String, String?)])
func findsFormat(_ head: String, _ expected: String?) {
  #expect(AudioFormatRules.fileExtension(head: Data(head.utf8)) == expected)
}

@Test("Opus以外のOggは、macOSに読ませない")
func findsCutShort() {
  let page = "OggS" + String(repeating: ".", count: 24)
  #expect(!AudioFormatRules.isCutShortByMac(head: Data((page + "OpusHead").utf8)))
  #expect(AudioFormatRules.isCutShortByMac(head: Data((page + "\u{1}vorbis.").utf8)))
  #expect(AudioFormatRules.isCutShortByMac(head: Data("OggS".utf8)))
  #expect(!AudioFormatRules.isCutShortByMac(head: Data("fLaC".utf8)))
}

@Test("同期の印で始まるMP3とAACを見分ける")
func findsFormatBySync() {
  #expect(AudioFormatRules.fileExtension(head: Data([0xFF, 0xFB, 0x90, 0x00])) == "mp3")
  #expect(AudioFormatRules.fileExtension(head: Data([0xFF, 0xF1, 0x50, 0x80])) == "aac")
  #expect(AudioFormatRules.fileExtension(head: Data([0xFF, 0x00])) == nil)
  #expect(AudioFormatRules.fileExtension(head: Data([0xFF])) == nil)
}
