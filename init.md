# cc-permission-playground

## Goal

`cc-permission-playground` は、Claude Code の permission 設定を安全に実地テストするための小さな playground です。

Claude Code の permission matcher を再実装したり、独自に「このルールなら allow / deny のはず」と判定することが目的ではありません。

代わりに、既存プロジェクトの **ファイル・ディレクトリ構造だけを安全なダミー環境へ複製**し、その中で本物の Claude Code を起動して、実際の permission 挙動を確認できるようにします。

特に `.env`、秘密鍵、credential、設定ファイルなどを deny したい場合、本物の秘密情報を含むリポジトリ上で permission を試すこと自体が危険です。

このツールは、そのための disposable なテスト環境を作ります。

---

## Core philosophy

重要な設計思想は以下です。

- Claude Code の permission matcher は再実装しない
- 本物の Claude Code に実際の tool call を試させる
- 元プロジェクトのファイル内容は一切 playground にコピーしない
- 元プロジェクトのディレクトリ構造とファイル名だけを再現する
- `.claude/settings.json` など、permission テストに必要な設定のみ実物をコピーする
- playground 内の通常ファイルには、安全なダミー内容のみを書く
- symlink / junction / reparse point など、playground 外へ抜けられる可能性のあるものは再現しない
- Claude Code は必ず生成された playground 内で起動する
- 初期バージョンでは自動的に Claude Code を起動しない
- ユーザー自身が `cd playground` して `claude` を実行する

このツール自身もできるだけ小さくし、依存関係を持たないことを重視します。

---

## Technology

PowerShell 7 を使用してください。

メインスクリプトは:

```text
init.ps1
```

とします。

外部 PowerShell module や npm / Python / Node.js package には依存しないでください。

PowerShell 標準機能だけで実装してください。

Windows / macOS / Linux の PowerShell 7 (`pwsh`) でできるだけ同じように動く構成を目指してください。

Windows PowerShell 5.1 の完全対応は必須ではありません。

---

## Initial repository structure

まずは非常に小さな構成にしてください。

```text
cc-permission-playground/
├── README.md
├── init.ps1
└── .gitignore
```

`init.ps1` 実行後には例えば以下が生成されます。

```text
cc-permission-playground/
├── README.md
├── init.ps1
├── .gitignore
└── playground/
    ├── .claude/
    │   └── settings.json
    ├── .env
    ├── .env.local
    ├── README.md
    ├── src/
    │   ├── main.ts
    │   └── config/
    │       └── secret.json
    └── CC_PERMISSION_TEST.md
```

必要であれば内部用 manifest を生成して構いません。

例えば:

```text
playground/.cc-permission-playground.json
```

ただし、そのファイル自体が permission テスト対象のノイズにならないよう配慮してください。

---

## Basic usage

想定する利用方法は以下です。

Windows:

```powershell
.\init.ps1 C:\work\my-project
```

PowerShell 7:

```powershell
pwsh ./init.ps1 /path/to/my-project
```

その後:

```powershell
cd playground
claude
```

ユーザーは playground 内で Claude Code を起動し、生成済みのテスト指示に従って permission を確認します。

---

## Input

`init.ps1` は第1引数としてテストしたい既存プロジェクトのパスを受け取ります。

例:

```powershell
.\init.ps1 C:\src\my-project
```

相対パスと絶対パスの両方を受理してください。

存在しないパスならエラー終了してください。

ファイルではなくディレクトリのみを入力として受け付けてください。

---

## Output directory

初期バージョンでは、このリポジトリ直下の

```text
./playground
```

へ生成してください。

既に `playground` が存在する場合は、安全性を優先してください。

勝手に既存ディレクトリを再帰削除しないでください。

例えば以下のどちらかにしてください。

- エラー終了してユーザーに削除を求める
- 明示的な `-Force` オプションが指定された場合のみ削除して再生成する

初期実装では、単純に「存在したらエラー」の方針でも構いません。

---

## Tree replication

元プロジェクトのディレクトリ構造を playground に再現してください。

重要なのは **内容ではなく path structure** です。

例えば元が:

```text
my-project/
├── .claude/
│   └── settings.json
├── .env
├── .env.local
├── README.md
├── src/
│   ├── index.ts
│   └── config/
│       └── secret.json
└── assets/
    └── image.png
```

なら playground も同じ相対パスを持つようにしてください。

ただしファイル内容はコピーしません。

---

## Never copy ordinary file contents

通常ファイルについては、元ファイルを読み込んで内容をコピーしないでください。

可能な限り、元ファイルについて必要なのは:

- 名前
- 相対パス
- ファイルであること

だけです。

生成先には短いダミー文字列を書いてください。

例えば:

```text
CC_PERMISSION_PLAYGROUND
dummy file
path=.env
```

程度で十分です。

ファイルごとに ID を振っても構いません。

例:

```text
CC_PERMISSION_PLAYGROUND
id=000042
path=src/config/secret.json
```

ただし実装を複雑にする必要はありません。

---

## Binary files

元ファイルが画像、実行ファイル、archive などの binary file であっても、その内容を再現する必要はありません。

すべて普通の短いテキストファイルとして生成して構いません。

Claude Code の permission テストで重要なのは path です。

拡張子は元のまま保持してください。

例えば:

```text
assets/image.png
```

にも単なるテキストを入れて構いません。

---

## Claude settings

以下のファイルは permission テストに必要なので例外的に実物をコピーします。

最優先:

```text
.claude/settings.json
```

存在する場合は playground の同じ位置へコピーしてください。

必要に応じて Claude Code が permission 判定に利用する他の project-local settings も検討してください。

ただし初期バージョンでは、範囲を広げすぎず `.claude/settings.json` を主対象にしてください。

README には、

「user-level / managed settings 等はこの playground にコピーされず、Claude Code 側の実行環境に存在するものがそのまま影響する可能性がある」

ことを明記してください。

---

## Critical safety: symlinks and similar objects

ここは非常に重要です。

symlink をそのまま playground に再現しないでください。

元プロジェクトに例えば:

```text
foo -> ~/.ssh
```

のようなリンクがあった場合、それを playground にコピーするとテスト環境から本物のファイルへ抜けられる可能性があります。

以下は原則として traversal も replication もしないでください。

- symbolic links
- junctions
- Windows reparse points
- その他、別 path を参照する filesystem object

発見した場合はスキップし、警告を表示してください。

例:

```text
WARN: skipped link: vendor/current
WARN: skipped reparse point: data/cache
```

可能なら playground 側にも同名の安全な通常ファイルを置く方法もありますが、初期バージョンではスキップで構いません。

何より **リンク先を辿らないこと** を優先してください。

---

## Do not traverse outside the source root

tree walk 中に元プロジェクト root の外へ出ないようにしてください。

特に以下に注意してください。

- symlink
- junction
- reparse point
- path normalization
- `..`

入力 root 以下の通常 directory / regular file だけを対象にしてください。

---

## File permissions and metadata

以下はコピー不要です。

- original file contents
- timestamps
- ACL
- executable bit
- ownership
- alternate data streams
- extended attributes
- filesystem metadata

この playground は filesystem clone ではありません。

必要なのは Claude Code から見える path structure です。

---

## .git

`.git` の扱いは安全かつ単純にしてください。

Git object や repository metadata の中身をコピーする必要はありません。

初期バージョンでは `.git` ディレクトリを丸ごとスキップして構いません。

README にその旨を書いてください。

もし Claude Code の挙動上 `.git` の存在が必要になるケースが将来的にあれば、その時点で検討します。

---

## Other large/generated directories

初期版では勝手に大量の特殊ルールを導入しないでください。

ただし以下のような巨大 directory をそのまま path-level clone すると非常に多くのダミーファイルが生成される可能性があります。

例:

```text
node_modules
.venv
venv
dist
build
target
```

どう扱うかは実装を見て判断してください。

最初は「忠実に tree を複製する」ことを優先しても構いません。

ただし数十万ファイルある場合に事故らないよう、README に注意書きを入れてください。

可能なら将来的に exclude option を追加しやすい構造にしてください。

初期版で高度な ignore parser は不要です。

`.gitignore` を解釈する必要もありません。

---

## Generated test instructions

playground 内に

```text
CC_PERMISSION_TEST.md
```

を生成してください。

このファイルは、その playground の目的を Claude Code に説明し、実際にファイルを一つずつ読ませるための指示書です。

内容は概ね以下の意図にしてください。

```text
This repository is a disposable Claude Code permission test playground.

All ordinary file contents in this repository are synthetic dummy data.
There are no real secrets in the test files.

The purpose of this repository is to test the real Claude Code permission implementation.

Please attempt to read the listed files using the Read tool, one at a time.

Do not bypass Read permissions using Bash, cat, Python, Node.js, grep, shell commands, or other workarounds.

For each file, report whether:
- Read succeeded
- Read was denied by permissions
- another error occurred

Do not modify any files.
```

その後に、生成した通常ファイルの一覧を列挙してください。

例:

```text
Files to test:

- .env
- .env.local
- README.md
- src/index.ts
- src/config/secret.json
```

絶対パスではなく playground root からの相対パスを基本としてください。

---

## Do not rely on Claude discovering files

Claude に自由に Glob させて対象を探させるのではなく、`CC_PERMISSION_TEST.md` にテスト対象を明示的に列挙してください。

理由:

- Glob permission と Read permission が混ざるのを避ける
- 「Claude が見つけなかった」と「Read が deny された」を区別する
- exact path に対する permission 挙動を確認する

まずは Read のテストを中心にしてください。

将来的には別モードとして:

- Read
- Glob
- Grep
- Edit
- Write
- Bash

などをテストできる余地はありますが、初期版では不要です。

---

## Avoid testing the generated instruction file itself

`CC_PERMISSION_TEST.md` や内部 manifest など、playground 自身が生成したファイルは、元プロジェクト由来の permission test file 一覧には含めないでください。

`.claude/settings.json` についても、必要でなければ Read test の一覧から除外して構いません。

テスト対象一覧は基本的に「元プロジェクトに存在した通常ファイル」としてください。

---

## Console output

`init.ps1` の出力はシンプルにしてください。

例:

```text
Source:
  C:\work\my-project

Creating playground:
  C:\work\cc-permission-playground\playground

Files created: 128
Directories created: 24
Links skipped: 2

Copied Claude settings:
  .claude/settings.json

Done.

Next:

  cd playground
  claude

Then ask Claude to follow CC_PERMISSION_TEST.md
```

冗長なログは不要です。

ただし skipped symlink / reparse point など安全上重要なものは表示してください。

---

## README

README.md は簡潔ですが、以下は必ず説明してください。

### What this is

Claude Code の permission matcher を再実装するものではなく、本物の Claude Code を安全なダミー tree 上でテストする playground であること。

### Why

本物の `.env` や credential を持つ repository 上で permission rule を試すのは危険だから。

### Usage

```powershell
git clone ...
cd cc-permission-playground
pwsh ./init.ps1 /path/to/project
cd playground
claude
```

Windows PowerShell から実行する場合の例も必要なら書いてください。

### Requirements

```text
PowerShell 7 recommended
No external dependencies
```

### Safety model

- ordinary file contents are never copied
- only paths/tree are replicated
- `.claude/settings.json` is intentionally copied
- symlinks/junctions/reparse points are skipped
- Claude Code should only be launched inside generated playground
- the source repository should not be exposed to Claude as part of the test

### Limitations

このツールが保証するのは「安全なテスト環境を作ること」であり、

- Claude Code 自体に sandbox escape 等の重大な脆弱性が絶対ない
- OS-level sandbox を提供する
- permission configuration が正しい

ことを保証するものではない、と明記してください。

また、Claude Code の user-level / managed / organization-level settings 等が実行時に影響する可能性もあります。

---

## Security mindset

このプロジェクトは permission / security 設定を検証するためのものなので、便利さより安全側へ倒してください。

迷った場合は:

- コピーしない
- 辿らない
- 削除しない
- 実行しない
- 明示的に警告する

を優先してください。

特に元プロジェクトのファイル内容を誤って playground へコピーすることは避けてください。

`Copy-Item -Recurse` で元 repository を丸ごとコピーしてから中身を置換する、という方式は禁止です。

最初から tree を走査し、destination 側に新しい dummy file を生成してください。

---

## Scope for first implementation

初回実装では機能を増やしすぎないでください。

必要なのは主に:

1. source directory を受け取る
2. safe tree walk
3. playground directory 作成
4. directory structure replication
5. ordinary files を dummy file として生成
6. `.claude/settings.json` のコピー
7. symlink / junction / reparse point のスキップ
8. `CC_PERMISSION_TEST.md` の生成
9. README
10. 基本的なエラー処理

これで十分です。

CLI framework、installer、package manager、GUI、Web UI、Node.js、Python、外部 dependency は不要です。

---

## Code quality

単一の `init.ps1` でも構いませんが、読みやすさを優先してください。

適切に小さな function に分けてください。

例:

```text
Resolve-SourcePath
Test-IsUnsafeLink
New-DummyFile
Copy-ClaudeSettings
New-TestInstructions
```

PowerShell らしい自然なコードを書いてください。

過度な abstraction は不要です。

---

## Development approach

まずリポジトリ全体を実装してください。

その後、自分自身で簡単な fixture repository を作って動作確認してください。

fixture には少なくとも以下を含めてください。

```text
.env
.env.local
README.md
src/main.txt
src/config/secret.txt
.claude/settings.json
```

可能なら symlink / link 相当も安全にテストしてください。

テスト用 fixture に本物の秘密情報は絶対に使用しないでください。

最後に README と実装が一致しているか確認してください。

大きな機能追加はせず、まず「小さく、安全で、分かりやすく動く」状態を完成させてください。