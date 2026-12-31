# PSXVoice2MPQ

<p align="center">
  <img src="assets/icon/app_icon.png" alt="PSXVoice2MPQ" width="128" height="128">
</p>

<p align="center">
  PlayStation 1版Diabloの音声ファイルをDevilutionX用のMPQ形式に変換するツール
</p>

<p align="center">
  <a href="https://github.com/bubio/PSXVoice2MPQ/releases/latest">
    <img src="https://img.shields.io/github/v/release/bubio/PSXVoice2MPQ" alt="Latest Release">
  </a>
  <a href="https://github.com/bubio/PSXVoice2MPQ/blob/main/LICENSE">
    <img src="https://img.shields.io/github/license/bubio/PSXVoice2MPQ" alt="License">
  </a>
  <a href="https://github.com/bubio/PSXVoice2MPQ/releases/latest">
    <img src="https://img.shields.io/github/downloads/bubio/PSXVoice2MPQ/total.svg" alt="Downloads">
  </a>
</p>

## 概要

PSXVoice2MPQは、PlayStation 1版Diabloのゲームディスクから音声データを抽出し、[DevilutionX](https://github.com/diasurgical/devilutionX)で使用可能なMPQアーカイブに変換します。

<p align="center">
  <img src="assets/images/screen_shot.png" alt="PSXVoice2MPQ App ScreenShot">
</p>


### 機能

- PS1版DiabloのSTREAMファイル（STREAM1-5.DIR/BIN）から音声を抽出
- VAG音声をWAVに変換（音楽は変換対象外）
- LAME または FFmpeg があれば MP3 に変換（どちらもなければ WAV のまま格納）
- DevilutionX互換のMPQアーカイブを作成
- VoiceFixer V2 または FlashSR で音声を高音質化（オプション）

### 対応言語（音声）

PS1版Diabloには以下の言語の音声ファイルが含まれています：

| Stream | 言語 | 地域 |
|--------|------|------|
| STREAM1 | 英語 | Europe/USA |
| STREAM2 | フランス語 | Europe/USA |
| STREAM3 | ドイツ語 | Europe/USA |
| STREAM4 | スウェーデン語 | Europe/USA |
| STREAM5 | 日本語 | 日本 |

## 対応プラットフォーム

| OS | アーキテクチャ |
|----|---------------|
| macOS | Intel / Appleシリコン |
| Windows | x86_64 / ARM64 |
| Linux | x86_64 / ARM64 |

## インストール

### macOS (Homebrew)

```bash
brew tap bubio/psxvoice2mpq
brew install --cask psxvoice2mpq
```

> **注意**: このアプリはAppleによるノータリゼーション（公証）を受けていないため、初回起動時にGatekeeperによってブロックされる場合があります。以下のいずれかの方法で回避できます：
>
> **方法1: ターミナルで隔離フラグを削除**
> ```bash
> xattr -cr /Applications/PSXVoice2MPQ.app
> ```
>
> **方法2: システム設定から許可**
> 1. アプリを開こうとしてブロックされた後
> 2. 「システム設定」→「プライバシーとセキュリティ」を開く
> 3. 「"PSXVoice2MPQ"は開発元を確認できないため、使用がブロックされました」の横にある「このまま開く」をクリック

### 直接ダウンロード

[Releases](https://github.com/bubio/PSXVoice2MPQ/releases)から OS と CPU に合ったファイルをダウンロードしてください。Linux 版は DEB、RPM、AppImage から選べます。

## 使い方

1. **PSXVoice2MPQを起動**
2. **入力フォルダを選択**: STREAM*.DIRとSTREAM*.BINファイルが含まれるフォルダを選択
3. **出力フォルダを選択**: MPQファイルの保存先を選択
4. 高音質化する場合は「設定」でモデルと実行場所を選択（下記参照）
5. 「MPQをビルド」をクリック。Google Colab を選んだ場合は「Colab で高音質化してビルド…」をクリック

### 出力ファイル

言語コード別にMPQファイルが生成されます：

- `en.mpq` - 英語音声
- `fr.mpq` - フランス語音声
- `de.mpq` - ドイツ語音声
- `sv.mpq` - スウェーデン語音声
- `ja.mpq` - 日本語音声

### DevilutionXでの使用

生成されたMPQファイルをDevilutionXのデータフォルダにコピーしてください：

- **macOS**: `~/Library/Application Support/diasurgical/devilution/`
- **Windows**: `%APPDATA%\diasurgical\devilution\`
- **Linux**: `~/.local/share/diasurgical/devilution/`、またはFlatpakでインストールした場合は、`~/.var/app/org.diasurgical.DevilutionX/data/diasurgical/devilution/`

DevilutionXを起動したことがあれば、出力先として自動的に設定されます。

## 音声の高音質化

「設定」で「音声を高音質化する」をオンにし、「モデル」と「実行場所」を選びます。選んだモデルで 11,025 Hz の音声を 44,100 Hz に変換してから MPQ を作成します。PC に Python をインストールする必要はありません。

| モデル | 「このPC」で実行できる環境 | 初回ダウンロード量（このPC） | Google Colab |
|---|---|---|---|
| VoiceFixer V2 | macOS・Windows・Linux の全対応環境（CPU） | 約 432 MB | 対応 |
| FlashSR | Apple シリコン搭載の Mac、macOS 14 以降（GPU） | 約 2.6 GB | 対応 |

Linux、Windows、Intel Mac で FlashSR を使う場合は、実行場所が自動的に Google Colab に切り替わります。

### このPCで処理する

「MPQをビルド」を押すと、初回はモデルをダウンロードしてから変換を始めます。音声は PC 内で処理されます。

### Google Colab で処理する

「Colab で高音質化してビルド…」を押すと、アプリが出力フォルダに `sr_input.zip` を作成します。この方法では、抽出した音声を Google Colab にアップロードします。

1. **Colab で変換する**。「Colab を開く」を押し、ブラウザで「ランタイム」→「すべてのセルを実行」を選びます。最初のセル（Input）の下にある「ファイルを選択」で `sr_input.zip` を指定し、`sr_output.zip` がダウンロードされるまでタブを開いておきます。
2. **結果を取り込んでビルドする**。アプリに戻って「次へ」を押します。`sr_output.zip` が自動で見つからない場合は手動で選択し、「取り込んでビルド」を押します。

### キャッシュとモデルの管理

高音質化が完了した音声はモデルごとに保存されます。ビルドを中断しても、同じモデルで再実行すると処理済みの音声を再利用できます。

「設定」の「キャッシュを削除」で高音質化の結果や一時ファイルを削除できます。ダウンロード済みのモデルは個別に削除でき、削除しても処理済みの音声はキャッシュに残ります。

## ソースからのビルド

### 必要なもの

- [Flutter](https://flutter.dev/) 3.50.4
- プラットフォーム別のビルドツール：
  - **macOS**: Xcode
  - **Windows**: Visual Studio（C++ワークロード）
  - **Linux**: Clang、CMake、Ninja、pkg-config、GTK 3 と liblzma の開発ライブラリ

### ビルドコマンド

```bash
# リポジトリをクローン
git clone https://github.com/bubio/PSXVoice2MPQ.git
cd PSXVoice2MPQ

# 依存関係をインストール
flutter pub get

# ビルド
flutter build macos --release  # macOS
flutter build windows --release  # Windows
flutter build linux --release  # Linux
```

## ライセンス

このプロジェクトはMITライセンスの下で公開されています。詳細は[LICENSE](LICENSE)ファイルを参照してください。

## 謝辞

- [DevilutionX](https://github.com/diasurgical/devilutionX) - DevilutionXは『ディアブロ』と『ヘルファイア』を多様なプラットフォームで動作
- [psx-tools](https://github.com/diasurgical/psx-tools) - PS版Diabloデータ変換ツール
- [StormLib](https://github.com/ladislav-zezula/StormLib) - MPQアーカイブライブラリ
- [VoiceFixer](https://github.com/haoheliu/voicefixer) - AI音声超解像（モデルの重みは CC BY 4.0）
- [FlashSR](https://github.com/jakeoneijk/FlashSR_Inference) - AI音声超解像（モデルの重みは Apache 2.0）
- [ONNX Runtime](https://github.com/microsoft/onnxruntime) - 推論エンジン
- PlayStation 1版Diablo - 開発: Climax Studios、販売: Electronic Arts

## 法的事項

このツールを使用するには、PlayStation 1版Diabloの正規コピーを所有している必要があります。本ツールには著作権で保護されたゲームアセットは含まれていません。
