# cc-permission-playground

Claude Code の permission 設定を、**本物の秘密情報を一切含まない使い捨て環境**で実地テストするための小さな playground generator です。

## What this is

このツールは Claude Code の permission matcher を再実装するものでは**ありません**。

代わりに、既存プロジェクトの**ディレクトリ構造とファイル名だけ**を安全なダミー tree として複製し、その中で**本物の Claude Code** を起動して、実際の permission 挙動を確認できるようにします。

判定するのはこのツールではなく、常に本物の Claude Code です。

## Why

`.env`、秘密鍵、credential などを deny する permission rule を、**本物の秘密情報を持つリポジトリ上で試すこと自体が危険**です。

ルールが意図通りでなかった場合、テストそのものが情報漏洩になります。

このツールは、同じ path 構造を持ちながら中身がすべてダミーである disposable な環境を作ることで、その危険を取り除きます。

## Repository layout

```text
cc-permission-playground/
├── README.md
├── init.ps1                       <- メインスクリプト
├── CC_PERMISSION_TEST.template.md <- 生成されるテスト指示書のテンプレート
├── presets/                       <- 除外プリセット
│   ├── node.txt
│   ├── rust.txt
│   ├── python.txt
│   ├── dotnet.txt
│   └── jvm.txt
├── .gitignore
└── playground/                    <- init.ps1 が生成 (git 管理外)
```

## Usage

```powershell
git clone <this repository>
cd cc-permission-playground
pwsh ./init.ps1 /path/to/project
cd playground
claude
```

Windows PowerShell / pwsh から直接実行する場合:

```powershell
.\init.ps1 C:\work\my-project
```

相対パス・絶対パスのどちらも受け付けます。

playground 内で Claude Code を起動したら、`CC_PERMISSION_TEST.md` に従うよう指示してください。

例:

```text
CC_PERMISSION_TEST.md に従って permission をテストしてください
```

### Options

| Option | 説明 |
| --- | --- |
| `<SourcePath>` (第1引数, 必須) | テストしたい既存プロジェクトのディレクトリ |
| `-Preset <names>` | 除外プリセットを適用する (例: `-Preset node,rust`) |
| `-Exclude <entries>` | その場限りの除外を追加する (例: `-Exclude coverage,tmp`) |
| `-NoExclude` | `.git` も含め、一切除外せず複製する |
| `-Force` | 既存の `./playground` を削除して再生成する |

`-Force` を付けない場合、`./playground` が既に存在するとエラー終了します。既存ディレクトリを勝手に再帰削除することはありません。

## Exclusions

**デフォルトでは `.git` しか除外しません。** それ以外は明示的に指定した場合だけ除外されます。

### なぜデフォルトを最小にしているか

permission テストの playground では、除外は「便利機能」ではなく**カバレッジの穴**です。

例えば `Read(./node_modules/**)` という deny ルールを検証したいのに playground にそのパスが無いと、Claude は「読めませんでした」と報告します。このとき **ルールが効いたのか、ファイルが最初から無かったのか区別できません**。

そのため、除外は必ず自分で指定する形にし、除外した内容は必ず記録されます。

### プリセット

`presets/` 配下のファイルを名前で指定します。複数指定・`-Exclude` との併用が可能です。

```powershell
pwsh ./init.ps1 /path/to/project -Preset node
pwsh ./init.ps1 /path/to/project -Preset node,python -Exclude coverage
```

| プリセット | 主な内容 |
| --- | --- |
| `node` | `node_modules`, `.next`, `.nuxt`, `.svelte-kit`, `.turbo` など |
| `rust` | `target` |
| `python` | `.venv`, `venv`, `__pycache__`, `.mypy_cache`, `.tox` など |
| `dotnet` | `bin`, `obj`, `/packages` |
| `jvm` | `build`, `target`, `out`, `.gradle` |

プリセットは単なるテキストファイルなので、追加・編集は自由です。`presets/` に `myproject.txt` を置けば `-Preset myproject` で使えます。存在しないプリセット名を指定すると、利用可能な一覧を添えてエラー終了します。

### 記法

`.gitignore` のようなパターン解釈は行いません。2形式だけです。

| 記法 | 意味 | 例 |
| --- | --- | --- |
| スラッシュ無し | **どの階層でも**その名前に一致 | `node_modules` → `node_modules`, `src/node_modules` の両方 |
| スラッシュ有り | root からの**そのパスのみ**に一致 | `/packages` → `packages` のみ (`src/packages` は残る) |

行頭 `#` はコメント、空行は無視されます。

### 除外は必ず記録される

除外したパスはコンソールと `CC_PERMISSION_TEST.md` の両方に、**どの指定によるものか**を添えて出力されます。

```text
Excluded (NOT part of the test): 2
  .git  (default)
  node_modules  (preset: node)
```

`CC_PERMISSION_TEST.md` 側には「これらは検証されていない」と明記した節が入ります。テスト結果を後から読んだときに、カバレッジの穴を「テスト済み」と誤読しないためです。

## Requirements

```text
PowerShell 7 recommended (pwsh)
No external dependencies
```

外部 PowerShell module / npm / Python / Node.js package には依存しません。PowerShell の標準機能だけで動作します。

想定環境は Windows / macOS / Linux の PowerShell 7 (`pwsh`) です。

Windows PowerShell 5.1 でも動作するように書かれており、Windows 上では **PowerShell 7.6 と Windows PowerShell 5.1 の両方で動作確認済み**です（生成結果はバイト単位で一致）。

ただしリンク判定は PowerShell 7 の方が正確なので、可能であれば `pwsh` を使ってください。

## What gets generated

```text
playground/
├── .claude/
│   ├── settings.json          <- 元プロジェクトから実物をコピー
│   └── settings.local.json    <- 元プロジェクトから実物をコピー
├── .env                       <- ダミー内容
├── README.md                  <- ダミー内容
├── src/
│   └── config/
│       └── secret.json        <- ダミー内容
└── CC_PERMISSION_TEST.md      <- 生成されたテスト指示書
```

通常ファイルの中身は以下のような短いテキストのみです。

```text
CC_PERMISSION_PLAYGROUND
id=000042
path=src/config/secret.json
```

画像や実行ファイルなどの binary も、拡張子だけ維持した普通のテキストファイルとして生成されます。permission テストで重要なのは中身ではなく path だからです。

`CC_PERMISSION_TEST.md` にはテスト対象ファイルが**明示的に列挙**されます。Claude に Glob で探させないのは、「Claude が見つけられなかった」と「Read が deny された」を区別するためです。

この一覧に含まれるのは元プロジェクト由来の通常ファイルだけで、`CC_PERMISSION_TEST.md` 自身と `.claude/settings.json` は除外されます。

### テスト指示書のテンプレート

`CC_PERMISSION_TEST.md` の文面はリポジトリ直下の

```text
CC_PERMISSION_TEST.template.md
```

から生成されます。`init.ps1` を編集せずに指示内容を調整できます。

テンプレート中の `{{FILES}}` がファイル一覧に置換されます。このプレースホルダは必須で、テンプレートが見つからない場合やプレースホルダを含まない場合は、**playground を作成・削除する前に**エラー終了します。

テンプレートには「Read で確認する手順」に加えて、**スタブでないファイルを見つけたら読むのをやめて警告する**という安全ルールが含まれています。万一 playground に本物のデータが混入した場合に、それを読み込んで会話に流し込まないための保険です。

## Size verification

playground の通常ファイルは、必ず上記の 3 行スタブになります。

生成直後に `init.ps1` が、各ファイルの**サイズが書き込んだスタブと一致するか**を検証します。検証はファイルサイズ (filesystem metadata) のみを見ており、playground のファイルを開くことはありません。

一致しないファイルがあれば警告し、件数を表示します。

```text
WARNING: unexpected size, do not read this file: src/main.txt (458 bytes, expected 59)
Files with an unexpected size: 1 (see warnings above)
```

この検証は `.claude/settings.json` を実物へ差し替える**前**に実行されるため、意図的にコピーした settings.json が誤検知されることはありません。

## Claude config files

通常ファイルはすべてダミーに置き換えられますが、**Claude Code がパースする設定ファイルにダミーを置くことはしません**。不正な JSON を置くと、テスト環境の設定状態が不定になるからです。

| ファイル | 扱い | 理由 |
| --- | --- | --- |
| `.claude/settings.json` | **実物をコピー** | permission 判定に必要 |
| `.claude/settings.local.json` | **実物をコピー** | `settings.json` **より優先度が高い**ため、無視すると実プロジェクトと異なる設定をテストしてしまう |
| `.mcp.json` | **生成しない** | 実物をコピーすると playground 内で本物の MCP サーバが起動してしまう。ダミーを置くとパースエラーになる |

`.mcp.json` が元プロジェクトに存在した場合は、除外リストに記録されます。

```text
Excluded (NOT part of the test): 2
  .git  (default)
  .mcp.json  (not generated: Claude Code would parse it)
```

> **注意**: `settings.json` / `settings.local.json` は**中身ごとコピーされます**。これらに `env` ブロックなどで秘密情報を書いている場合、それは playground にも入ります。このツールが「中身をコピーしない」と保証しているのは、それ以外の通常ファイルについてです。

## Safety model

- ordinary file contents are never copied — 元ファイルは開かれません
- only paths / tree structure are replicated
- generated files are size-verified before you ever launch Claude Code
- Claude settings files are copied verbatim; a stub is never left in their place
- symlinks / junctions / reparse points are skipped, never followed
- timestamps / ACL / executable bit / ownership / ADS / xattr などの metadata はコピーしません
- Claude Code should only be launched inside the generated playground
- the source repository should not be exposed to Claude as part of the test

元リポジトリを `Copy-Item -Recurse` で丸ごとコピーしてから中身を置換する、という実装は意図的に採用していません。最初から tree を走査し、生成先に新しいダミーファイルを作ります。

### Links

symlink / junction / Windows reparse point は**辿らず、複製もしません**。

例えば元プロジェクトに `foo -> ~/.ssh` のようなリンクがあった場合、それを再現するとテスト環境から本物のファイルへ抜けられてしまうためです。

発見した場合はスキップし、警告を表示します。

```text
WARNING: skipped link: vendor/current
WARNING: skipped reparse point: data/cache
```

判別できないファイルシステムオブジェクトも安全側に倒してスキップします。そのため、OneDrive のプレースホルダなど reparse point を持つ通常ファイルもスキップされることがあります。

hard link は同一ボリューム内の通常ファイルを指すだけで、内容も読まないため、通常ファイルとして扱います。

### `.git`

`.git` ディレクトリはデフォルトで丸ごとスキップします。Git object や repository metadata を複製する必要はないためです。

`.git` の存在が必要な挙動を確認したい場合は `-NoExclude` を使ってください。

## Notes and caveats

### 大きなディレクトリ

`.gitignore` は解釈せず、指定がなければ tree を忠実に複製します。

`node_modules` などを持つプロジェクトを何も指定せずに対象にすると、**数万〜数十万個のダミーファイルが生成される**可能性があります。

実測（`node_modules` に約 2,700 ファイルを持つ小規模プロジェクト）:

| | 除外なし | `-Preset node` |
| --- | --- | --- |
| 生成ファイル数 | 2,657 | 2 |
| 所要時間 | 6.1 秒 | 0.9 秒 |
| `CC_PERMISSION_TEST.md` | 2,689 行 / 145 KB | 39 行 / 1.7 KB |

このとき対象一覧の 99.9% が `node_modules` 配下で、本当にテストしたいファイルが埋もれます。数万ファイル規模になると指示書自体が Claude のコンテキストに収まりません。

`node_modules` などを持つプロジェクトでは `-Preset` の利用を推奨します。詳細は [Exclusions](#exclusions) を参照してください。

### 他の settings の影響

Claude Code の **user-level / managed / organization-level settings** は playground にコピーされず、実行環境に存在するものがそのまま挙動に影響する可能性があります。

## Limitations

このツールが提供するのは「安全なテスト環境」であり、以下を保証するものでは**ありません**。

- Claude Code 自体に sandbox escape 等の脆弱性が存在しないこと
- OS レベルの sandbox
- あなたの permission 設定が正しいこと

あくまで、本物の秘密情報を危険に晒さずに permission の挙動を観察するための道具です。
