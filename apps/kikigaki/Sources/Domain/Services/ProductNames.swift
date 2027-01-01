/// 製品や技術の名前を、カタカナから正式なつづりに直す対応表。
///
/// 文字起こしの部品は「タイプスクリプト」のように聞こえたまま書くことがある。読むときに直し、機械の原文は変えない。
/// 普段からカタカナで書く語（サーバー、エージェントなど）と、ほかの意味でも使う語（カーソル、ラスト、スイフトなど）は入れない。
public enum ProductNames {
  /// 長い語の一部に出てきても、ほかの意味にならない名前。「タイプスクリプトエンジニア」の中も直す。
  static let distinctive: [(heard: String, written: String)] = [
    // AIと開発の道具
    ("アンソロピック", "Anthropic"), ("アンドロイドスタジオ", "Android Studio"), ("イレブンラボ", "ElevenLabs"),
    ("インテリジェイ", "IntelliJ"), ("エージェントコア", "AgentCore"), ("エージェントコアランタイム", "AgentCore Runtime"),
    ("エックスコード", "Xcode"), ("エムシーピー", "MCP"), ("オープンエーアイ", "OpenAI"), ("ギットハブ", "GitHub"),
    ("ギットハブアクションズ", "GitHub Actions"), ("ギットハブコパイロット", "GitHub Copilot"), ("ギットラボ", "GitLab"),
    ("クロード", "Claude"), ("クロードインクローム", "Claude in Chrome"), ("クロードオーパス", "Claude Opus"),
    ("クロードコード", "Claude Code"), ("クロードソネット", "Claude Sonnet"), ("クロードデスクトップ", "Claude Desktop"),
    ("クロードハイク", "Claude Haiku"), ("コンテキストセブン", "Context7"), ("サカナエーアイ", "Sakana AI"),
    ("ジェットブレインズ", "JetBrains"), ("ジェミニシーエルアイ", "Gemini CLI"), ("ジュピターノートブック", "Jupyter Notebook"),
    ("ステーブルディフュージョン", "Stable Diffusion"), ("ストランズエージェンツ", "Strands Agents"),
    ("ストランズエージェント", "Strands Agents"), ("チャットジーピーティー", "ChatGPT"), ("ディープシーク", "DeepSeek"),
    ("テンソルフロー", "TensorFlow"), ("ナノバナナ", "Nano Banana"), ("ネオビム", "Neovim"),
    ("ノートブックエルエム", "NotebookLM"), ("バーテックスエーアイ", "Vertex AI"), ("パープレキシティ", "Perplexity"),
    ("パイトーチ", "PyTorch"), ("ハギングフェイス", "Hugging Face"), ("ビジュアルスタジオ", "Visual Studio"),
    ("ビジュアルスタジオコード", "Visual Studio Code"), ("ビットバケット", "Bitbucket"), ("ブイエスコード", "VS Code"),
    ("ボルトドットニュー", "Bolt.new"), ("ミッドジャーニー", "Midjourney"), ("ラマインデックス", "LlamaIndex"),
    ("ラングスミス", "LangSmith"), ("ランググラフ", "LangGraph"), ("ラングチェーン", "LangChain"),
    // 言語、画面、枠組み
    ("アンリアルエンジン", "Unreal Engine"), ("イーエスリント", "ESLint"), ("ウェブアセンブリ", "WebAssembly"),
    ("ウェブジーエル", "WebGL"), ("ウェブジーピーユー", "WebGPU"), ("ウェブソケット", "WebSocket"), ("ウェブパック", "webpack"),
    ("エクスプレスジェイエス", "Express.js"), ("エスリント", "ESLint"), ("エヌピーエム", "npm"),
    ("オブジェクティブシー", "Objective-C"), ("ゴーラング", "Golang"), ("コトリンマルチプラットフォーム", "Kotlin Multiplatform"),
    ("シーシャープ", "C#"), ("シープラスプラス", "C++"), ("ジェイクエリ", "jQuery"), ("ジェイクエリー", "jQuery"),
    ("ジェットパックコンポーズ", "Jetpack Compose"), ("ジャバスクリプト", "JavaScript"), ("スイフトユーアイ", "SwiftUI"),
    ("ストリームリット", "Streamlit"), ("スプリングブート", "Spring Boot"), ("スベルトキット", "SvelteKit"),
    ("スリージェイエス", "Three.js"), ("ターボレポ", "Turborepo"), ("ターンスタック", "TanStack"),
    ("ターンスタックスタート", "TanStack Start"), ("ターンスタックルーター", "TanStack Router"),
    ("タイプスクリプト", "TypeScript"), ("タンスタック", "TanStack"), ("タンスタッククエリ", "TanStack Query"),
    ("タンスタッククエリー", "TanStack Query"), ("タンスタックスタート", "TanStack Start"),
    ("タンスタックフォーム", "TanStack Form"), ("タンスタックルーター", "TanStack Router"), ("ティーアールピーシー", "tRPC"),
    ("テイルウィンド", "Tailwind"), ("テイルウィンドシーエスエス", "Tailwind CSS"), ("ナクストジェイエス", "Nuxt.js"),
    ("ネクストジェイエス", "Next.js"), ("ネクストジェーエス", "Next.js"), ("ネストジェイエス", "NestJS"),
    ("ノードジェイエス", "Node.js"), ("ノードジェーエス", "Node.js"), ("ハスケル", "Haskell"), ("ピーエイチピー", "PHP"),
    ("ピーエヌピーエム", "pnpm"), ("ビュージェイエス", "Vue.js"), ("ファストエーピーアイ", "FastAPI"), ("ララベル", "Laravel"),
    ("リアクトクエリ", "React Query"), ("リアクトネイティブ", "React Native"), ("リアクトルーター", "React Router"),
    ("ルビーオンレイルズ", "Ruby on Rails"), ("ワードプレス", "WordPress"),
    // データベースとクラウド
    ("アパッチカフカ", "Apache Kafka"), ("アマゾンベッドロック", "Amazon Bedrock"), ("イーシーツー", "EC2"),
    ("イベントブリッジ", "EventBridge"), ("エーダブリューエス", "AWS"), ("エーダブルエス", "AWS"), ("エスキューライト", "SQLite"),
    ("エヌジンエックス", "nginx"), ("エラスティックサーチ", "Elasticsearch"), ("エンジンエックス", "nginx"),
    ("オースゼロ", "Auth0"), ("オープンサーチ", "OpenSearch"), ("オープンテレメトリ", "OpenTelemetry"),
    ("オープンテレメトリー", "OpenTelemetry"), ("クーバネティス", "Kubernetes"), ("クーベネティス", "Kubernetes"),
    ("クバネティス", "Kubernetes"), ("グーグルクラウド", "Google Cloud"), ("クラウドウォッチ", "CloudWatch"),
    ("クラウドフォーメーション", "CloudFormation"), ("クラウドフレア", "Cloudflare"),
    ("クラウドフレアワーカーズ", "Cloudflare Workers"), ("クラウドフロント", "CloudFront"), ("グラフキューエル", "GraphQL"),
    ("グラフキューリ", "GraphQL"), ("グラフケール", "GraphQL"), ("サークルシーアイ", "CircleCI"), ("ジーアールピーシー", "gRPC"),
    ("ジーシーピー", "GCP"), ("スーパーベース", "Supabase"), ("ステップファンクションズ", "Step Functions"),
    ("スパベース", "Supabase"), ("セージメーカー", "SageMaker"), ("ダイナモディービー", "DynamoDB"),
    ("ダイナモデービー", "DynamoDB"), ("テラフォーム", "Terraform"), ("ドッカー", "Docker"),
    ("ドッカーコンポーズ", "Docker Compose"), ("ドッカーハブ", "Docker Hub"), ("ドッカーファイル", "Dockerfile"),
    ("ニューレリック", "New Relic"), ("ネットリファイ", "Netlify"), ("ピージーベクター", "pgvector"),
    ("ビッグクエリ", "BigQuery"), ("ビッグクエリー", "BigQuery"), ("ファーゲート", "Fargate"),
    ("ファイアストア", "Firestore"), ("ファイアベース", "Firebase"), ("ファイヤーストア", "Firestore"),
    ("ファイヤーベース", "Firebase"), ("プラネットスケール", "PlanetScale"), ("ページャーデューティー", "PagerDuty"),
    ("ヘロク", "Heroku"), ("ポストグレス", "Postgres"), ("ポストグレスキューエル", "PostgreSQL"),
    ("マイエスキューエル", "MySQL"), ("モンゴディービー", "MongoDB"), ("モンゴデービー", "MongoDB"),
    ("ラムダウェブアダプター", "Lambda Web Adapter"),
    // 1文字ずつ読む略語
    ("アールディーエス", "RDS"), ("アイディーイー", "IDE"), ("エイチティーエムエル", "HTML"), ("エーピーアイ", "API"),
    ("エスエスアール", "SSR"), ("エスキューエル", "SQL"), ("エスディーケー", "SDK"), ("エスピーエー", "SPA"),
    ("エルエルエム", "LLM"), ("オーアールエム", "ORM"), ("オープンエーピーアイ", "OpenAPI"), ("シーアイシーディー", "CI/CD"),
    ("シーエスエス", "CSS"), ("シーエルアイ", "CLI"), ("シーピーユー", "CPU"), ("ジーピーティー", "GPT"), ("ジーピーユー", "GPU"),
    ("ユーアールエル", "URL"),
  ]

  /// 短いか、ほかの語の一部にもなる名前。前後がカタカナでないときだけ直す。
  static let whole: [String: String] = [
    "アジュール": "Azure", "アンギュラー": "Angular", "アンシブル": "Ansible", "アンチグラビティ": "Antigravity",
    "アンプリファイ": "Amplify", "イスティオ": "Istio", "ウィンドサーフ": "Windsurf", "ウブンツ": "Ubuntu",
    "ウブントゥ": "Ubuntu", "エススリー": "S3", "オーオース": "OAuth", "オブシディアン": "Obsidian", "オラマ": "Ollama",
    "ギット": "Git", "クラウドラン": "Cloud Run", "グラファナ": "Grafana", "クリックハウス": "ClickHouse",
    "ゴースティ": "Ghostty", "コーデックス": "Codex", "コグニート": "Cognito", "コトリン": "Kotlin",
    "コパイロット": "Copilot", "コボル": "COBOL", "コンフルエンス": "Confluence", "ザピアー": "Zapier",
    "ジェミニ": "Gemini", "ジェミニー": "Gemini", "ジャバ": "Java", "ジャンゴ": "Django", "ジラ": "Jira",
    "スヴェルト": "Svelte", "ストーリーブック": "Storybook", "スノーフレーク": "Snowflake", "スベルト": "Svelte",
    "スラック": "Slack", "スワッガー": "Swagger", "ゾッド": "Zod", "データドッグ": "Datadog", "ディスコード": "Discord",
    "デヴィン": "Devin", "デノ": "Deno", "デビン": "Devin", "ドリズル": "Drizzle", "トレロ": "Trello",
    "ナクスト": "Nuxt", "ナンパイ": "NumPy", "ノーション": "Notion", "バーセル": "Vercel", "パイソン": "Python",
    "パインコーン": "Pinecone", "フィグマ": "Figma", "フラッター": "Flutter", "プリズマ": "Prisma", "プルミ": "Pulumi",
    "プレイライト": "Playwright", "プロトバフ": "Protobuf", "ベッドロック": "Bedrock", "ポスグレ": "Postgres",
    "ポスグレス": "Postgres", "ポッドマン": "Podman", "ホノ": "Hono", "マストラ": "Mastra", "ラバブル": "Lovable",
    "リアクト": "React", "リナックス": "Linux", "リモーション": "Remotion", "レイルズ": "Rails", "レプリット": "Replit",
    "ヴィート": "Vite", "ヴィテスト": "Vitest",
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
