# Kikigaki

講演を録音するだけで日本語の講演ノートができる、本人専用のMacアプリ。要件の正は [docs/要件定義.md](docs/要件定義.md)。

Swiftのアプリは `apps/kikigaki/` にある。F1〜F20を実装済みで、実機での確認はこれから。使い方は [docs/使い方.md](docs/使い方.md)。

## 使い方（利用者向け）

- 機能を追加したいときは、要件定義の番号を添えて「F1を作って」のように指示
- 要件を変えたいときは「要件定義の〇〇を変えて」と指示
- エラーが出たらエラーメッセージを貼り付けて「直して」と指示
- `pnpm verify` で品質チェック（変更後に実行）

### コマンド一覧

```sh
pnpm verify            # 品質チェック（lint、測定用スクリプトと画面の規則のテスト）
pnpm lint:fix          # 自動フォーマット
pnpm app:check         # Swiftのビルド、テスト、書式
pnpm app:build         # Kikigaki.app の組み立て（macOSだけ）
scripts/loop-once.sh   # Loopを1回だけ実行
scripts/loop.sh        # 最大5回までLoopを反復（LOOP_MAX_ITERATIONSで調整）
```

Loopを使う場合は [docs/loop-engineering.md](docs/loop-engineering.md) の初期設定、Issue信頼境界、auto-merge条件に従う。Loop関連コマンドは `.claude/commands/loop-*.md` に定義する。

---

## Claude Code への指示（利用者は読まなくてOK）

### 出力言語

- ユーザーへの応答・説明・質問・作業報告はすべて日本語で書く
- コードコメント、コミットメッセージ、PR タイトル・本文、Issue、ドキュメントも日本語で書く
- コード識別子（変数名・関数名・ファイル名）、コマンド、ライブラリ名、エラーメッセージの引用は原文のまま残す
- Conventional Commits のプレフィックス（`feat:` `fix:` など）は英語のまま、説明部分を日本語にする

### Kikigaki の開発

- 作業の前に [AGENTS.md](AGENTS.md) の必須ルールを読む。録音を止めない、音声をMacの外に出さない（例外はAGENTS.mdのとおり）、の2つを必ず守る
- 要件は docs/要件定義.md、今の段階と残作業は docs/実装計画.md で確認する
- Kikigakiの機能は `apps/kikigaki/` にSwiftで作る
- LinuxのコンテナではmacOS用のコード（SwiftUI、AVAudioEngineなど）をビルドも実行もできない。Swiftがあれば、ほかの層のテストは動く。確認できなかったことは、そのまま報告する

### 品質チェック

`pnpm verify` は現在、lint、測定用スクリプトのテスト、画面の規則のテストを実行する。`apps/kikigaki/` を変えたら `pnpm app:check` も実行する。詳しくは docs/品質チェック・テスト規約.md を参照する。
変更後は必ず `pnpm verify` を実行して全パスすることを確認する。

### 詳細ルール

詳細な設計ルールは必要に応じて docs/ を読むこと:

- docs/要件定義.md — 要件の正。ほかの文書と食い違えばこれに従う
- docs/実装計画.md — 段階と残作業
- docs/使い方.md — 導入、スマホからの接続、当日の使い方
- docs/Windowsで使う.md — Windows版の導入と、Mac版との違い
- docs/段階0測定手順.md — 文字起こし部品の比べ方
- docs/サービスコンセプト.md — 目的と考え方の要約
- docs/アーキテクチャ.md — Swiftアプリの層・依存方向・処理の分離
- docs/インフラストラクチャ規約.md — 保存先・公開範囲・導入
- docs/リポジトリ層設計規約.md — SQLiteの扱い
- docs/フロントエンド規約.md、docs/フロントエンドアーキテクチャ.md、docs/スタイルガイド.md — 画面
- docs/品質チェック・テスト規約.md、docs/テストガイドライン.md — チェックとテスト方針
- docs/純粋関数切り出し調査結果.md — 単体で試す規則の一覧
- docs/loop-engineering.md — Loop運用と安全境界
