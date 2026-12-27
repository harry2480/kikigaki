# Kikigaki

講演を録音するだけで日本語の講演ノートができる、Mac用のアプリです。文字起こしはMacの中で行い、翻訳とノート作成にはClaudeを使います。画面はMacとスマホのブラウザから開きます。

本人専用のツールで、インターネット全体への公開や複数人での利用は想定していません。

> **現状**: 要件定義が終わり、これから段階0（文字起こしの精度の確認）に入るところです。Swiftのアプリはまだありません。

## できるようにすること

- 講演を区切りながら最長6時間録音し、途中で落ちても直前の数秒を除いて残す
- 話の切れ目ごとに原文を、約1分ごとに日本語訳を表示する
- 講演ごとに、要点、キーワード、日本語訳、整えた原文をMarkdownにまとめる
- 通信がなくても録音と文字起こしを続け、戻ったら翻訳とノートを作る

詳しくは [要件定義](docs/要件定義.md)、進み具合は [実装計画](docs/実装計画.md) を参照してください。

## 技術

| 役割 | 使うもの |
|---|---|
| アプリ | Swift 6、macOS 14以降 |
| 録音 | AVAudioEngine |
| 文字起こし | transcribe.cpp + Cohere Transcribe 2（予備: FluidAudio） |
| 翻訳とノート | Claude Codeの `claude -p` |
| 画面 | Hummingbird、HTMLとJavaScript、Server-Sent Events |
| 保存 | SQLite（GRDB）、WAV、Markdown |
| スマホからの接続 | Tailscale Serve |

## リポジトリの構成

```text
kikigaki/
├── docs/                # 要件定義と設計の規約
├── apps/webapp/         # 元のテンプレートのNext.jsサンプル（Kikigakiでは使わない）
├── .claude/             # Claude Code用のスキルとコマンド
├── .github/workflows/   # CI、Dependabotの自動マージ
├── AGENTS.md            # AIエージェント共通の指針
└── CLAUDE.md            # Claude Code向けの指針
```

Swiftのアプリは `apps/kikigaki/` に追加する予定です。

## ドキュメント

- [サービスコンセプト](docs/サービスコンセプト.md)
- [アーキテクチャ](docs/アーキテクチャ.md)
- [実行環境と配布](docs/インフラストラクチャ規約.md)
- [画面の実装方針](docs/フロントエンドアーキテクチャ.md)、[フロントエンド規約](docs/フロントエンド規約.md)、[スタイルガイド](docs/スタイルガイド.md)
- [品質チェック](docs/品質チェック・テスト規約.md)、[テストガイドライン](docs/テストガイドライン.md)

## 開発コマンド

現在のコマンドは、設定ファイルと `apps/webapp/` のサンプルが対象です。

| コマンド | 内容 |
|---|---|
| `pnpm install` | 依存の導入 |
| `pnpm verify` | 品質チェック（lint → prisma generate → typecheck → test → depcruise） |
| `pnpm lint:fix` | 自動フォーマット |
| `pnpm knip` | 未使用コードの検出 |

## 依存関係の更新

Dependabotが毎週月曜に更新PRを作ります。patch/minor更新はCIが成功すると自動でマージされ、major更新とGitHub Actionsの更新は手動で判断します。設定は [docs/loop-engineering.md](docs/loop-engineering.md#github設定) を参照してください。
