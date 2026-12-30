# ci-shared

`LuminBlue` 組織のリポジトリ群が共通で使う GitHub Actions Composite Actions と、同期する CI 設定ファイルの原本を管理するリポジトリです。先行事例として `HighBridgeDragon/skills-shared` の構成（Composite Actions ＋ `sync/` 原本配布 ＋ `gh actions-lock` による SHA 固定）を踏襲しています。

## 1. 構成

```text
ci-shared/
├── .gitattributes
├── .github/
│   ├── dependabot.yml
│   └── workflows/
│       ├── actions.lock
│       ├── ci.yml                  # ubuntu-latest 上での自己検証
│       └── verify-lockfile.yml     # actions.lock 整合検証
├── actions/
│   ├── node-biome-ci/
│   │   └── action.yml              # Node.js / Biome / Vitest / tsup 共通 CI
│   └── swift-ci/
│       └── action.yml              # SwiftPM build / test 実行
├── sync/
│   ├── files/
│   │   ├── node-uxp/
│   │   │   └── .github/
│   │   │       ├── dependabot.yml  # npm / GitHub Actions 週次更新 + 7 日待機
│   │   │       └── workflows/
│   │   │           └── verify-lockfile.yml
│   │   └── swift/
│   │       └── .github/
│   │           ├── dependabot.yml  # Swift 依存の groups 集約 + 7 日待機
│   │           └── workflows/
│   │               └── swift.yml   # paths フィルタ・timeout-minutes 付きテンプレート
│   ├── repos.txt                   # 同期先リポジトリ一覧（<repo> <profile>）
│   └── sync.sh                     # Draft PR 配布スクリプト
└── README.md
```

## 2. Composite Action ではなくテンプレート同期も併用する理由

- `on.pull_request.paths`・`concurrency`・`timeout-minutes` は GitHub Actions の仕様上、呼び出し側のワークフローファイルに書く必要があります。
- `gh actions-lock` は他リポジトリの Reusable Workflow（`jobs.<id>.uses`）をロック対象外とするため、Composite Action（`actions/swift-ci`）とテンプレート原本同期（`sync/files/`）を組み合わせています。

## 3. バージョニング

- 下流は完全な semver タグで参照し、`gh actions-lock` で commit SHA を固定します。
- 公開済みタグは付け替えません。変更時は新しいタグを発行します。
- 本リポジトリは `LuminBlue` 組織専用です（他組織からの利用はサポートしません）。

## 4. `actions/swift-ci` インターフェース

| Input | 必須 | 既定値 | 説明 |
| :--- | :--- | :--- | :--- |
| `package-path` | いいえ | `.` | `Package.swift` がある相対ディレクトリ（パストラバーサルを拒否） |
| `verbose` | いいえ | `true` | `swift build` / `swift test` に `-v` を付けるか（`true` または `false`） |

## 5. `actions/node-biome-ci` インターフェース

| Input | 必須 | 既定値 | 説明 |
| :--- | :--- | :--- | :--- |
| `node-version` | いいえ | `22` | セットアップする Node.js のバージョン指定 |
| `audit-level` | いいえ | `high` | `npm audit` の失敗閾値（`low` / `moderate` / `high` / `critical`） |

`ci.yml` 本体は `luminmarcus` と `lumincaption` でパッケージ化手順に差分があるため、各リポジトリ側で呼び出し定義（`permissions: {}`・`concurrency`・`timeout-minutes`・`persist-credentials: false`）を管理し、共通の `verify-lockfile.yml` と `dependabot.yml` のみを `sync/files/node-uxp/` で同期します。

## 6. 同期手順

```bash
# 差分確認（既定は dry-run）
bash sync/sync.sh

# 変更を適用し Draft PR を作成
bash sync/sync.sh --apply --pr
```
