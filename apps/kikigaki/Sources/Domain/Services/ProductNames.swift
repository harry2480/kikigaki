/// 製品や技術の名前を、カタカナから正式なつづりに直す対応表。
///
/// 文字起こしの部品は「タイプスクリプト」のように聞こえたまま書くことがある。読むときに直し、機械の原文は変えない。
/// 普段からカタカナで書く語（サーバー、エージェントなど）と、ほかの意味でも使う語（カーソル、ラスト、スイフトなど）は入れない。
public enum ProductNames {
  /// 長い語の一部に出てきても、ほかの意味にならない名前。「タイプスクリプトエンジニア」の中も直す。
  private static let distinctive: [(heard: String, written: String)] = [
    ("アンソロピック", "Anthropic"), ("エージェントコア", "AgentCore"),
    ("エージェントコアランタイム", "AgentCore Runtime"), ("エムシーピー", "MCP"),
    ("オープンエーアイ", "OpenAI"), ("ギットハブ", "GitHub"), ("ギットハブアクションズ", "GitHub Actions"),
    ("ギットラボ", "GitLab"), ("クーバネティス", "Kubernetes"), ("クバネティス", "Kubernetes"),
    ("クラウドフレア", "Cloudflare"), ("クラウドフロント", "CloudFront"),
    ("グラフキューエル", "GraphQL"), ("クロード", "Claude"), ("クロードインクローム", "Claude in Chrome"),
    ("クロードコード", "Claude Code"), ("ジャバスクリプト", "JavaScript"),
    ("スーパーベース", "Supabase"), ("ストランズエージェント", "Strands Agents"),
    ("ストランズエージェンツ", "Strands Agents"), ("ターボレポ", "Turborepo"),
    ("タイプスクリプト", "TypeScript"), ("タンスタック", "TanStack"),
    ("タンスタックスタート", "TanStack Start"), ("タンスタックルーター", "TanStack Router"),
    ("チャットジーピーティー", "ChatGPT"), ("テイルウィンド", "Tailwind"),
    ("テラフォーム", "Terraform"), ("テンソルフロー", "TensorFlow"), ("ドッカー", "Docker"),
    ("ドッカーファイル", "Dockerfile"), ("ネクストジェイエス", "Next.js"),
    ("ノートブックエルエム", "NotebookLM"), ("ノードジェイエス", "Node.js"),
    ("パープレキシティ", "Perplexity"), ("ハギングフェイス", "Hugging Face"),
    ("パイトーチ", "PyTorch"), ("ファイアベース", "Firebase"), ("ファイヤーベース", "Firebase"),
    ("ブイエスコード", "VS Code"), ("ポストグレス", "Postgres"),
    ("マイエスキューエル", "MySQL"), ("ラングチェーン", "LangChain"),
    ("リアクトネイティブ", "React Native"), ("ワードプレス", "WordPress"),
  ]

  /// 短いか、ほかの語の一部にもなる名前。前後がカタカナでないときだけ直す。
  private static let whole: [String: String] = [
    "アンギュラー": "Angular", "ギット": "Git", "グラファナ": "Grafana", "コーデックス": "Codex",
    "コトリン": "Kotlin", "コパイロット": "Copilot", "ジェミニ": "Gemini", "ジェミニー": "Gemini",
    "ジャバ": "Java", "ストーリーブック": "Storybook", "スノーフレーク": "Snowflake",
    "スラック": "Slack", "データドッグ": "Datadog", "ドリズル": "Drizzle", "ノーション": "Notion",
    "バーセル": "Vercel", "パイソン": "Python", "フィグマ": "Figma", "プリズマ": "Prisma",
    "プレイライト": "Playwright", "マストラ": "Mastra", "ラバブル": "Lovable", "リアクト": "React",
    "リナックス": "Linux", "リモーション": "Remotion", "レプリット": "Replit",
  ]

  /// 長い名前から先に探し、「クロードコード」を「Claudeコード」にしない。
  private static let ordered = distinctive.map { (heard: Array($0.heard), written: $0.written) }
    .sorted { $0.heard.count > $1.heard.count }

  public static func spell(_ text: String) -> String {
    guard text.unicodeScalars.contains(where: { (0x30A1...0x30FC).contains($0.value) }) else {
      return text
    }
    var result = ""
    var rest = text[...]
    while let first = rest.first {
      let isKatakana = isKatakana(first)
      let run = rest.prefix { Self.isKatakana($0) == isKatakana }
      rest = rest[run.endIndex...]
      append(isKatakana ? spell(run: run) : String(run), to: &result)
    }
    return result
  }

  /// カタカナの続き1つを直す。「クロード・モネ」のような中点を含む名前は、人の名前のことが多いので直さない。
  private static func spell(run: Substring) -> String {
    if run.contains("・") { return String(run) }
    if let written = whole[String(run)] { return written }
    let letters = Array(run)
    var result = ""
    var index = 0
    while index < letters.count {
      if let name = ordered.first(where: { letters[index...].starts(with: $0.heard) }) {
        append(name.written, to: &result)
        index += name.heard.count
      } else {
        result.append(letters[index])
        index += 1
      }
    }
    return result
  }

  /// 英字の名前が隣の英字とくっついて、1つの語に見えないようにする。
  private static func append(_ text: String, to result: inout String) {
    if let last = result.last, let first = text.first, isLatin(last), isLatin(first) {
      result += " "
    }
    result += text
  }

  private static func isKatakana(_ character: Character) -> Bool {
    ("ァ"..."ヺ").contains(character) || character == "ー" || character == "・"
  }

  private static func isLatin(_ character: Character) -> Bool {
    character.isASCII && (character.isLetter || character.isNumber)
  }
}
