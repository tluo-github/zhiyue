<img src="docs/icon.png" width="96" alt="Zhiyue アイコン">

# Zhiyue

**Typora のタイポグラフィ美学にインスパイアされた、無料・完全オフラインの macOS / Windows 向けミニマル Markdown リーダー。**

[English](README.md) | [简体中文](README.zh-CN.md) | [繁體中文](README.zh-TW.md) | 日本語 | [한국어](README.ko.md)

Zhiyue は、ローカルの Markdown ドキュメントを快適に読むことだけに特化したリーダーです。アカウント登録不要・サブスクリプション不要・ネットワーク通信ゼロで、美しい組版、オフライン Highlight.js シンタックスハイライト、OS ネイティブな操作性を提供します。

## 主な機能

- **ネイティブ＆超軽量**：macOS は純粋な SwiftUI + WebKit（約 2.5 MB）、Windows は WinUI 3 + WebView2（インストーラー約 18 MB）。高速起動・完全オフライン動作
- **Finder クイックルック対応（macOS）**：`ZhiyueQuickLook` 拡張を内蔵。Finder で `.md` ファイルを選んでスペースキーを押すだけで、整形＆ハイライト済みプレビューを瞬時に表示
- **5 種類の Typora 風テーマ**：**GitHub（自動ライト/ダーク）**、**GitHub Light**、**Night**、**Newsprint**、**Vue**。ウィンドウタイトルバーと自然に調和
- **オフライン Highlight.js シンタックスハイライト**：35 以上の言語をオフライン内蔵。言語ラベル表示＆ワンクリックコピーに対応
- **豊富な Markdown 表現**：GFM テーブル、チェックボックス付きタスクリスト、打ち消し線、GitHub / Obsidian 形式の Callout カード（`NOTE` / `TIP` / `IMPORTANT` / `WARNING` / `CAUTION`）、`==ハイライト==`、YAML Front Matter の表示切替、相対パス画像（クリックでライトボックス拡大表示）、相対 `.md` リンク遷移
- **快適な読書サポート**：スクロール連動の折りたたみ式アウトライン（TOC）・語数/読了目安表示、ドキュメント内検索、外部エディタでの保存を検知してスクロール位置を保ったまま自動リロード
- **書き出し機能**：**PDF** および単一ファイル **HTML** への書き出しに対応
- **5 言語対応**：日本語・English・简体中文・繁體中文・한국어。システム言語に追従、またはアプリ内から再起動なしで即時切替可能

## インストール

### macOS（Homebrew 推奨）

Apple Developer ID で署名・Apple 公証済みのため、インストール後すぐに起動できます：

```bash
brew tap tluo-github/zhiyue https://github.com/tluo-github/zhiyue
brew install --cask zhiyue
```

アップデート：`brew upgrade --cask zhiyue` · アンインストール：`brew uninstall --cask zhiyue`

### 直接ダウンロード（macOS & Windows）

[GitHub Releases](https://github.com/tluo-github/zhiyue/releases/latest) からダウンロード：

- **macOS (Apple Silicon)**：`Zhiyue-<version>-arm64.dmg`
- **macOS (Intel)**：`Zhiyue-<version>-x86_64.dmg`
- **Windows インストーラー**（`.md` の「プログラムから開く」に追加・管理者権限不要）：`Zhiyue_<version>_x64-setup.exe`
- **Windows ポータブル版**（展開して `Zhiyue.exe` を実行）：`Zhiyue_<version>_x64-portable.zip`

## ショートカット

| 操作 | macOS | Windows |
| :--- | :--- | :--- |
| Markdown ファイルを開く | `⌘O` | `Ctrl+O` |
| 新規 Markdown ファイル（編集モード） | `⌘N` | `Ctrl+N` |
| 編集モードの切替 | `⌘E` | `Ctrl+E` |
| 保存 / 別名で保存 | `⌘S` / `⇧⌘S` | `Ctrl+S` / `Ctrl+Shift+S` |
| アウトライン（TOC）切替 | `⇧⌘O` | `Ctrl+Shift+O` |
| ドキュメント内検索 / 次 / 前 | `⌘F` / `⌘G` / `⇧⌘G` | `Ctrl+F` / `F3` / `Shift+F3` |
| Front Matter 表示切替 | `⇧⌘M` | `Ctrl+Shift+M` |
| 拡大 / 縮小 / リセット | `⌘+` / `⌘-` / `⌘0` | `Ctrl++` / `Ctrl+-` / `Ctrl+0` |
| ファイルを再読み込み | `⌘R` | `Ctrl+R` |
| Finder / エクスプローラーで表示 | `⇧⌘R` | `Ctrl+Shift+R` |
| HTML 書き出し | `⇧⌘E` | `Ctrl+Shift+E` |
| PDF 書き出し / 印刷 | `⇧⌘P` | `Ctrl+P` |

## アーキテクチャ

- `shared/web/`：macOS と Windows で 100% 共有されるオフライン描画エンジン（`markdown-it`、`Highlight.js`、`themes.css`、`renderer.js`）
- `Zhiyue/` & `ZhiyueQuickLook/`：ネイティブ macOS SwiftUI アプリ＆Finder Quick Look 拡張
- `windows/`：ネイティブ Windows アプリ（WinUI 3 / C#、ネイティブコードにコンパイル）。本文は WebView2 で描画
- `.github/workflows/build-windows.yml`：GitHub Actions による Windows インストーラー / ポータブル zip 自動ビルド

## ソースからビルド

### macOS

Xcode と [XcodeGen](https://github.com/yonaskolb/XcodeGen) が必要です：

```bash
./scripts/build.sh --run     # ローカルビルド＆起動
./scripts/install.sh         # /Applications へインストール・Quick Look 有効化・.md 既定アプリ設定
./scripts/release-macos.sh   # arm64 + x86_64 の署名・公証・DMG/ZIP 作成
```

### Windows

.NET 10 SDK と Visual Studio C++ ビルドツールが必要です：

```powershell
.\scripts\build-windows.ps1            # インストーラーとポータブル zip を dist/ に作成
.\scripts\build-windows.ps1 -Install   # 現在のユーザーへのインストールも実行
```
