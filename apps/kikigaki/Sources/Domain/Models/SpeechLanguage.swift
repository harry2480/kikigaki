/// 講演の言語。値は文字起こしの部品に渡す符号と同じ。
public enum SpeechLanguage: String, Sendable, Codable, CaseIterable {
  case auto
  case english = "en"
  case japanese = "ja"
  case chinese = "zh"
  case korean = "ko"
  case french = "fr"
  case german = "de"
  case italian = "it"
  case spanish = "es"
  case portuguese = "pt"
  case greek = "el"
  case dutch = "nl"
  case polish = "pl"
  case vietnamese = "vi"
  case arabic = "ar"

  public var label: String {
    switch self {
    case .auto: "自動で判定"
    case .english: "英語"
    case .japanese: "日本語"
    case .chinese: "中国語"
    case .korean: "韓国語"
    case .french: "フランス語"
    case .german: "ドイツ語"
    case .italian: "イタリア語"
    case .spanish: "スペイン語"
    case .portuguese: "ポルトガル語"
    case .greek: "ギリシャ語"
    case .dutch: "オランダ語"
    case .polish: "ポーランド語"
    case .vietnamese: "ベトナム語"
    case .arabic: "アラビア語"
    }
  }
}
