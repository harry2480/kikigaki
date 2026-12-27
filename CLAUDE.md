# Kikigaki

講演を録音するだけで日本語の講演ノートができる、本人専用のMacアプリ。要件の正は [docs/要件定義.md](docs/要件定義.md)。

Swiftのアプリはまだ無く、`apps/webapp/` は元のテンプレートのNext.jsサンプルとして残っている。

## 使い方（利用者向け）

- 機能を追加したいときは、要件定義の番号を添えて「F1を作って」のように指示
- 要件を変えたいときは「要件定義の〇〇を変えて」と指示
- エラーが出たらエラーメッセージを貼り付けて「直して」と指示
- `pnpm verify` で品質チェック（変更後に実行）

### コマンド一覧

`dev`、`test`、`db` は `apps/webapp/` のサンプルが対象。

```sh
pnpm dev               # 開発サーバー起動
pnpm verify            # lint → prisma generate → typecheck → unit test → depcruise
pnpm test:unit         # Unit テスト
pnpm test:integration  # Integration テスト（要 DATABASE_URL, INTEGRATION_TEST=true）
pnpm lint:fix          # 自動フォーマット
pnpm db:migrate        # DBマイグレーション作成・適用
pnpm knip              # 未使用コード検出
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

- 作業の前に [AGENTS.md](AGENTS.md) の必須ルールを読む。録音を止めない、音声をMacの外に出さない、の2つを必ず守る
- 要件は docs/要件定義.md、今の段階と残作業は docs/実装計画.md で確認する
- Kikigakiの機能は `apps/kikigaki/`（予定）にSwiftで作る。`apps/webapp/` に作らない
- スキル `add-feature`、`add-page`、`add-api-integration`、`db-table`、`design-ui` とコマンド `/init-pj`、`/setup-remote`、`/infra`、`/e2e` は、Next.js、Prisma、Supabase、Vercelを前提とするwebappサンプル用。Kikigakiの実装には使わない
- LinuxのコンテナではmacOS用のコードをビルドも実行もできない。確認できなかったことは、そのまま報告する

### webappサンプルのアーキテクチャ

ここから「テスト」までは `apps/webapp/` だけに適用する。

pnpm workspace monorepo。`apps/webapp/` に Next.js 15 App Router アプリ。

バックエンド (`src/backend/`) は DDD 4層構造:

```
依存方向: presentation → application → domain ← infrastructure
```

- **domain** — ビジネスルール。外部依存なし。最内層
- **application** — UseCase。domain のみ依存（infrastructure 直接参照禁止、Gateway interface 経由）
- **infrastructure** — Gateway/Repository 実装。domain の interface を implements
- **presentation** — composition（唯一の DI ポイント、全層参照可）、loaders（読み取り）、actions（副作用）

### webappサンプルのファイル配置ルール

```
src/backend/
├── domain/
│   ├── models/          # ドメインモデル (.model.ts)
│   ├── services/        # ドメインサービス (.service.ts)
│   ├── gateways/        # Gateway interface (.gateway.ts)
│   └── repositories/    # Repository interface (.repository.ts)
├── application/
│   └── usecases/        # UseCase (.usecase.ts)
├── infrastructure/
│   ├── adapters/        # Gateway 実装 (.adapter.ts) — 本番 + Stub
│   ├── repositories/    # Repository 実装 (.repository.ts)
│   └── db/              # DB接続 (prisma-client.ts)
└── presentation/
    ├── composition/     # DI組み立て (.composition.ts)
    ├── loaders/         # データ取得 (.loader.ts)
    └── actions/         # 副作用 (.action.ts, 'use server')
```

### webappサンプルの Key Rules

- ファイル命名: kebab-case + レイヤーサフィックス
- Rich Domain Model 必須。バリデーション・生成はモデル自身のメソッドで行う
- サービス（UseCase, Domain Service）はクラスベース + コンストラクタ DI。関数エクスポート禁止
- Domain 層のエラーは `Result<T, E>` 型で返す。Application/Infrastructure は throw
- 外部 API の Gateway は必ず Stub 実装を用意し、Composition で環境変数に応じて切り替え
- `index.ts` バレルエクスポート禁止
- API Route 原則不使用（loaders + Server Actions パターン）
- Server Component デフォルト。`'use client'` は必要な場合のみ

### webappサンプルのテスト

- Unit: domain + application（Gateway はモック、外部依存なし）
- Integration: infrastructure（`INTEGRATION_TEST=true` + `DATABASE_URL` が未設定ならスキップ）
- テストパス: `test/unit/`, `test/integration/`（ソース構造を mirror）

### 品質チェック

`pnpm verify` は lint → prisma generate → typecheck → unit test → depcruise を順に実行する。
コード変更後は必ず `pnpm verify` を実行して全パスすることを確認する。

### 詳細ルール

詳細な設計ルールは必要に応じて docs/ を読むこと:

- docs/要件定義.md — 要件の正。ほかの文書と食い違えばこれに従う
- docs/実装計画.md — 段階と残作業
- docs/サービスコンセプト.md — 目的と考え方の要約
- docs/アーキテクチャ.md — Swiftアプリの層・依存方向・処理の分離
- docs/インフラストラクチャ規約.md — 保存先・公開範囲・導入
- docs/リポジトリ層設計規約.md — SQLiteの扱い
- docs/フロントエンド規約.md、docs/フロントエンドアーキテクチャ.md、docs/スタイルガイド.md — 画面
- docs/品質チェック・テスト規約.md、docs/テストガイドライン.md — チェックとテスト方針
- docs/純粋関数切り出し調査結果.md — 単体で試す規則の一覧
- docs/loop-engineering.md — Loop運用と安全境界
