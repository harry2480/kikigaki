# Kikigaki

講演を録音するだけで日本語の講演ノートができる、Mac用のアプリです。文字起こしはMacの中で行い、翻訳とノート作成にはClaudeを使います。画面はMacとスマホのブラウザから開きます。

本人専用のツールで、インターネット全体への公開や複数人での利用は想定していません。

> **現状**: アプリは一通り作りましたが、実機のMacとマイクではまだ試していません。段階0（文字起こしの精度、速さ、電池の測定）もこれからです。

## できるようにすること

- 講演を区切りながら最長6時間録音し、途中で落ちても直前の数秒を除いて残す
- 話の切れ目ごとに原文を、約1分ごとに日本語訳を表示する
- 講演ごとに、要約、要点、まとめ、キーワード、日本語訳、整えた原文をMarkdownにまとめる
- 講演が終わると、誰の発言かを付け、名前を変えられる
- 通信がなくても録音と文字起こしを続け、戻ったら翻訳とノートを作る

詳しくは [要件定義](docs/要件定義.md)、進み具合は [実装計画](docs/実装計画.md) を参照してください。

## 技術

| 役割 | 使うもの |
|---|---|
| アプリ | Swift 6、macOS 14.2以降 |
| 録音 | AVAudioEngine（マイク）、Core Audioのtap（Macの中の音） |
| 文字起こし | transcribe.cpp + Cohere Transcribe 2（予備: FluidAudio） |
| 話者の識別 | FluidAudio（pyannote community-1） |
| 翻訳とノート | Claude Codeの `claude -p` |
| 画面 | Hummingbird、HTMLとJavaScript、Server-Sent Events |
| 保存 | SQLite（GRDB）、WAV、Markdown |
| スマホからの接続 | Tailscale Serve |

## リポジトリの構成

```text
kikigaki/
├── apps/kikigaki/       # Swiftのアプリ
├── docs/                # 要件定義と設計の規約
├── tools/bench/         # 段階0の測定用スクリプト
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
