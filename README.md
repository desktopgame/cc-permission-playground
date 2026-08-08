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
| `-Force` | 既存の `./playground` を削除して再生成する |

`-Force` を付けない場合、`./playground` が既に存在するとエラー終了します。既存ディレクトリを勝手に再帰削除することはありません。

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
│   └── settings.json      <- 元プロジェクトから実物をコピー
├── .env                   <- ダミー内容
├── README.md              <- ダミー内容
├── src/
│   └── config/
│       └── secret.json    <- ダミー内容
└── CC_PERMISSION_TEST.md  <- 生成されたテスト指示書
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

## Safety model

- ordinary file contents are never copied — 元ファイルは開かれません
- only paths / tree structure are replicated
- generated files are size-verified before you ever launch Claude Code
- `.claude/settings.json` is intentionally copied (permission 判定に必要なため)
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

`.git` ディレクトリは丸ごとスキップします。Git object や repository metadata を複製する必要はないためです。

将来 `.git` の存在が必要になるケースが出てきた場合に、改めて検討します。

## Notes and caveats

### 大きなディレクトリ

初期バージョンは `.gitignore` を解釈せず、tree を忠実に複製します。

`node_modules`、`.venv`、`dist`、`build`、`target` などを含むプロジェクトを対象にすると、**数万〜数十万個のダミーファイルが生成される**可能性があります。

生成に時間がかかる、あるいは `CC_PERMISSION_TEST.md` が巨大になると感じた場合は、小さめのプロジェクトで試すか、`init.ps1` 冒頭の `$script:ExcludedNames` に除外したい名前を追加してください。

```powershell
$script:ExcludedNames = @('.git', 'node_modules', '.venv')
```

### 他の settings の影響

この playground にコピーされるのは project-local の `.claude/settings.json` だけです。

Claude Code の **user-level / managed / organization-level settings** は playground にコピーされず、実行環境に存在するものがそのまま挙動に影響する可能性があります。

`.claude/settings.local.json` など他の project-local ファイルも、初期バージョンではコピー対象外です。

## Limitations

このツールが提供するのは「安全なテスト環境」であり、以下を保証するものでは**ありません**。

- Claude Code 自体に sandbox escape 等の脆弱性が存在しないこと
- OS レベルの sandbox
- あなたの permission 設定が正しいこと

あくまで、本物の秘密情報を危険に晒さずに permission の挙動を観察するための道具です。
