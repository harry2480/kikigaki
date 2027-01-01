# Kikigaki

講演を録音するだけで日本語の講演ノートができる、Mac用のアプリです。文字起こしはMacの中で行い、翻訳とノート作成にはClaudeを使います。画面はMacとスマホのブラウザから開きます。

本人専用のツールで、インターネット全体への公開や複数人での利用は想定していません。

> **現状**: 要件定義のF1〜F20を作り、実機のMacで、マイクとMacの中の音の録音、文字起こし、翻訳、ノート作成、スマホからの表示が動いています。6時間の連続録音、録音中の強制終了からの復旧、電池の減り、実際のZoom、会場での利用はまだ確かめていません。

## できること

### 録音中

- マイクの音か、Zoomなど1つのアプリの音か、Macの音すべてを選んで録る
- 話している途中から原文を、発言ごとに日本語訳を表示する
- 録音を止めずに次の講演へ区切り、聞き取りの誤りをその場で直す
- 途中で落ちても直前の数秒を除いて残し、通信がなくても録音と文字起こしを続ける

1回の録音は最長6時間を想定しています。

### 講演の後

- 要約、要点、まとめ、キーワード、日本語訳、整えた原文を、講演ごとにMarkdownにまとめる
- 誰の発言かを付け、話者の名前を変える
- 聞き取りが怪しい所を、候補から選んで直す
- 講演の内容に質問する、複数の講演を1つにまとめる
- YouTubeの動画と配信中のライブを、URLから文字起こしする
- 録音済みの音声や動画（MP4、MOVなど）をまとめてドロップし、並べた順に文字起こしする、スライド写真を並べる
- 音声を聞き直す、WAVで書き出す（Macのブラウザだけ。スマホでは、怪しい所や直している文の短い音だけを聞ける）
- 講演を後から分ける、文字起こしをやり直す、削除する

詳しくは [要件定義](docs/要件定義.md)、進み具合は [実装計画](docs/実装計画.md) を参照してください。

## 使い始める

macOS 14.2以降のMac、Xcode、pnpm、ログイン済みのClaude Codeを使います。動くことを確かめたのは、Apple SiliconのMacだけです。Windows 11でも動くように作ってありますが、実物のPCではまだ確かめていません。手順は [Windowsで使う](docs/Windowsで使う.md) にあります。

1. 依存を入れて組み立てる

   ```sh
   pnpm install
   pnpm app:build
   ```

2. 文字起こしのモデルを `~/Kikigaki/models/` に置く
3. `apps/kikigaki/.build/Kikigaki.app` を「アプリケーション」に移して起動する
4. ブラウザで `http://127.0.0.1:8787` を開く

モデルの名前、話者の識別、スマホからの接続、APIクレジットの設定は [導入と使い方](docs/使い方.md) にあります。

## データの扱い

- 録音、文字起こし、ノートは、すべてMacの `~/Kikigaki` に保存する。音声はMacの外に送らない。例外は、スマホで「音を聞く」を押したときに、本人の端末へ送る1つの文の短い音だけ
- 翻訳、ノート、質問の答えのために、文字にした文章だけをClaudeに送る
- アプリはMacの中（127.0.0.1）だけで受け付ける。スマホからはTailscaleを通し、登録した本人だけが使える
- APIキーを使うときは、macOSのキーチェーンだけに置く

## 技術

| 役割 | 使うもの |
|---|---|
| アプリ | Swift 6、macOS 14.2以降 |
| 録音 | AVAudioEngine（マイク）、Core Audioのtap（Macの中の音） |
| 文字起こし | transcribe.cpp + Cohere Transcribe 2（予備: FluidAudio） |
| 話者の識別 | FluidAudio（pyannote community-1）。Windowsではtranscribe.cpp（Nemotron 3 Diarization） |
| 翻訳とノート | Claude Codeの `claude -p`（APIキーがあれば月次のAPIクレジットを先に使い、切れたらサブスク） |
| 画面 | Hummingbird、HTMLとJavaScript、Server-Sent Events |
| 保存 | SQLite（GRDB）、WAV、Markdown |
| スマホからの接続 | Tailscale Serve |

## リポジトリの構成

```text
kikigaki/
├── apps/kikigaki/       # Swiftのアプリ
├── docs/                # 要件定義と設計の規約
├── tools/bench/         # 段階0の測定用スクリプト
├── scripts/             # Loopの実行、PRのマージ
├── .claude/             # Claude Code用のスキルとコマンド
├── .github/workflows/   # CI、Dependabotの自動マージ
├── AGENTS.md            # AIエージェント共通の指針
└── CLAUDE.md            # Claude Code向けの指針
```

## ドキュメント

- [導入と使い方](docs/使い方.md)
- [サービスコンセプト](docs/サービスコンセプト.md)
- [アーキテクチャ](docs/アーキテクチャ.md)
- [実行環境と配布](docs/インフラストラクチャ規約.md)
- [画面の実装方針](docs/フロントエンドアーキテクチャ.md)、[フロントエンド規約](docs/フロントエンド規約.md)、[スタイルガイド](docs/スタイルガイド.md)
- [品質チェック](docs/品質チェック・テスト規約.md)、[テストガイドライン](docs/テストガイドライン.md)
- [Loopの運用](docs/loop-engineering.md)

## 開発コマンド

| コマンド | 内容 |
|---|---|
| `pnpm install` | 依存の導入 |
| `pnpm verify` | 品質チェック（lint、測定用スクリプトと画面の規則のテスト） |
| `pnpm lint:fix` | 自動フォーマット |
| `pnpm app:check` | Swiftのビルド、テスト、書式 |
| `pnpm app:build` | `Kikigaki.app` の組み立て（macOSだけ） |

## 依存関係の更新

Dependabotが毎週月曜に更新PRを作ります。patch/minor更新はCIが成功すると自動でマージされ、major更新とGitHub Actionsの更新は手動で判断します。設定は [docs/loop-engineering.md](docs/loop-engineering.md#github設定) を参照してください。
