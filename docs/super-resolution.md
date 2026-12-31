# 音声超解像（VoiceFixer / ONNX）仕様

**結論**: AudioSR を廃止し、VoiceFixer を ONNX 化したモデルを ONNX Runtime でアプリ内から直接推論する。ユーザーに Python は要求しない。
モデルは前段（ファイル全体、GRU を含む）と後段（畳み込みのみ）の 2 グラフに分ける。長いファイルも、後段を文脈付きの区間に分けてそのままつなぐだけで、全体を一度に処理した結果と一致する。クロスフェードは使わない。リサンプリング（soxr_hq 相当）もグラフに含める。
VoiceFixer は低域まで作り直すので、子音やアタックが欠ける。このため、出力のうち 4.8kHz 以下を元の音声に差し替え、VoiceFixer からは高域だけを使う（聴き比べで採用）。
実行環境はローカル（ONNX Runtime、Dart FFI）と Google Colab（同じ ONNX モデルを GPU で実行し、zip で受け渡し）から選べる。FlashSR は検証中（後述の「FlashSR（検証中）」）。

変換スクリプトとリファレンス実装: `tools/voicefixer_onnx/`（M4 の CPU で、STREAM5 の 732 ファイル・約 2 時間分が 63 分。ピークメモリは 3.7GB 以下）

---

## 数件だけで試す

リポジトリ直下で次のコマンドを実行する。引数を省くと `assets/test/STREAM5.DIR` と同名の BIN からマップ順に日本語音声を3件選ぶ。

```sh
fvm dart tool/sample_stream.dart
# 別の入力で5件試す場合
fvm dart tool/sample_stream.dart ../psx-tools/ps1_assets/STREAM5.DIR 5
```

表示された `input` と `output` をアプリの入力・出力フォルダにそれぞれ指定する。通常の出力先を選ぶと、既存の MPQ が数件分の MPQ で上書きされる。作成済みのフォルダは繰り返し使える。同じ件数で再生成すると別フォルダになる。

高音質化のキャッシュは通常のビルドと共通。処理時間を測る場合は未変換の音声を使う。全件をビルドするときは入力・出力の両方を元に戻す。

## 全体の流れ

```
[抽出] STREAM → VAG → WAV(11kHz)                          ← 既存処理
   │
   ├─ ローカル: ONNX Runtime で推論（Isolate 内）──────┐
   │                                                 ▼
   └─ Colab:  エクスポート(zip) → ノートブック → インポート(zip)
                                                     ▼
                     超解像キャッシュ（モデル・入力ハッシュで管理）
                                                     ▼
[ビルド] キャッシュがあれば 44.1kHz に差し替え → MP3 → MPQ   ← 既存処理
```

- 対象はこれまでと同じく、map に載っている WAV だけ（1 言語あたり約 730 ファイル、約 2 時間分）。
- キャッシュがないファイルは元の 11kHz WAV のまま使い、ログに件数を出す。ビルドは止めない。

## モデル

| グラフ | 入力 → 出力 | 処理 | サイズ |
|---|---|---|---|
| `vf_front.onnx` | `wav11k` [1,1,n]（11025Hz、-1.0〜1.0）→ `unet_in` [1,2,T,128]、`orig44k` [1,1,4n] | soxr_hq と同じ 4 倍アップサンプル（6638 タップの FIR）→ STFT → mel → 雑音除去（双方向 GRU） | 38MB |
| `vf_back.onnx` | `unet_in` [1,2,Tc,128] → `wav44k` [1,1,Tc×441+1764] | UNet → ボコーダ（どちらも畳み込みのみ） | 394MB |
| `vf_post.onnx` | `orig44k`, `vf44k` [1,1,4n] → `wav44k` [1,1,4n] | 4.8kHz 以下を元の音声に差し替え: `vf + LP(orig − vf)`（線形位相 FIR 1023 タップ） | 4KB |

元の重みは VoiceFixer（コードは MIT、重みは CC-BY-4.0, Haohe Liu）。

### アプリ側の処理（`pipeline.py` の `restore()` を Dart に移植する）

1. 前段を、ファイル全体に対して 1 回実行する（95 秒のファイルでも 0.3GB）。
2. 後段: T ≤ 3072 フレーム（約 30.7 秒）なら一括で実行する。それより長い場合は、区間 1536 フレームに前後 768 フレームの文脈を付けて実行する（境界は 64 フレーム単位）。各結果から文脈の部分を捨ててそのままつなぐ。最後の区間は末尾まで残す。
3. 結果をつないだ出力の、1244 サンプル目から 4n サンプルを切り出す（固定遅延）。
4. 後処理グラフに、前段が出力した `orig44k` と、3 の結果を渡す。
5. ファイル全体のピークが 1.0 を超えたら正規化する。

- 分割した場合も、全体を一度に処理した結果との一致は SNR 75〜86dB。後段に一度に渡す長さを 3072 フレームまでにしているのは、3584 フレームでメモリが 3.3GB から 5.3GB に跳ねるため。
- 本家の中央トリム（出力長と入力長の差の半分を捨てる）は、入力長によって 2〜7ms ずれる。分割すると切れ目で音が欠けたり重なったりするので使わない。このため、出力は本家と比べて一定の時間ずれる（音質は変わらない）。
- 30 秒を超えるファイル（stream5 では 39 個）は、文脈の分だけ計算量が約 1.9 倍になる。
- `tools/voicefixer_onnx/export.py` でモデルを作り、`pipeline.py` がリファレンス実装。Python が必要なのは、開発者がモデルを作り直すときだけ。

### 配布

- 3 つの ONNX ファイルは、このリポジトリの GitHub Releases に置く（タグ `model-data-voicefixer-1`。プレリリース扱いで Latest にはしない。ビルド用ワークフローは `v` で始まるタグのリリースでだけ動く）。アプリには同梱しない。
- モデルがないまま「このPC」でビルドを始めたとき、ビルドの最初の手順としてダウンロードする（設定画面にダウンロードボタンは置かない。ダウンロード中に別のビルドを始めたり、高音質化なしで終わったりしないため）。進捗はビルドの進捗に出し、途中から再開でき、SHA-256 で検証してからアプリのデータディレクトリに置く。
- ビルド中はビルドボタンがキャンセルボタンに変わる（別のキャンセルボタンは置かない）。ダウンロード中も同じボタン。ダウンロード中に押すと「ダウンロードを続ける／変換を中止／高音質化せずに続ける」を選ばせる。高音質化せずに続けても設定はオンのまま。ダウンロードの失敗はビルドの失敗として、原因をアラートに出す。
- キャンセルは、通信が止まっていてもすぐに効くようにする（接続・応答待ち・受信のすべてをキャンセルと競わせる。クライアントを閉じるだけでは、止まった接続の待ちが終わらない）。
- 重みのライセンス（CC-BY-4.0）の表記は、アプリの「ライセンス」画面と Releases の説明に載せる。

## ONNX Runtime の組み込み

- ONNX Runtime の C API を `dart:ffi` から呼ぶ。バインディングは `tool/ffigen_onnxruntime.dart` で `third_party/onnxruntime/onnxruntime_c_api.h` から生成する（`lib/src/third_party/onnxruntime.g.dart`）。
- 同梱には Dart の native assets を使う。`hook/build.dart` が、ターゲットの OS と CPU に合った公式リリースのアーカイブ（1.23.2、macOS・Windows・Linux の x64 と arm64）をダウンロードし、固定した SHA-256 で検証してから、ライブラリを code asset として登録する。Flutter がこれを各 OS のアプリに同梱する（macOS のリリースビルドではユニバーサルバイナリになる）。Xcode のプロジェクトファイルや CMake は変更しない。
- オフラインでビルドするときは、user define の `onnxruntime_library` で、展開済みのライブラリを指定する。
- VoiceFixer の実行プロバイダは CPU だけ（CoreML は可変長入力でモデル構築に失敗した）。FlashSR ではローカル GPU を使う方針に変えた（「FlashSR（検証中）」を参照）。
- 推論は専用の Isolate で 1 ファイルずつ行う。セッションは 1 つ作って使い回す。スレッド数は ONNX Runtime の既定（物理コア数）にする。
- キャンセルは、メインの Isolate から `OrtRunOptions` の terminate フラグを立てて行う（実測では 4ms で止まる）。結果は一時ファイルに書いてからリネームするので、キャンセルしても書きかけのキャッシュは残らない。

## 設定

`settings.json` に保存する。旧 `audioSr*` キーは読まずに削除する。

| キー | 値 | 既定 |
|---|---|---|
| `sr.engine` | `none` / `voicefixer` / `flashsr` | `none` |
| `sr.lastEngine` | `voicefixer` / `flashsr`（オフにしても選んだモデルを覚えておく） | `voicefixer` |
| `sr.backend` | `local` / `colab` | `local` |

- 超解像をオンにしたときだけ、モデル（VoiceFixer / FlashSR）と実行場所（このPC / Google Colab）を表示する。local でモデルがまだない場合は、最初のビルドでダウンロードすることとサイズ（VoiceFixer 432MB、FlashSR 2.6GB）を表示する。ビルド中は超解像の設定を変えられない。
- FlashSR をアプリ内で実行できないコンピュータ（今は Apple シリコンの Mac 以外）では「このPC」を選べず、FlashSR を選ぶと Colab に切り替わる。
- Colab のときは、メイン画面の「Colab で高音質化してビルド」から書き出し、Colab で変換、結果の取り込みとビルドへ進む。書き出し済みならダイアログから再開する。ビルドはキャッシュにある結果を使い、ローカルのモデルは不要。
- 所要時間の目安を表示する（ローカル CPU で、音声の長さの約半分。M4 で 1 言語あたり約 1 時間）。
- 超解像が有効なときの MP3 品質（`-V 4`）は現行のまま。AudioSR 用だった「VAG→WAV 変換時の gain 2.0」は廃止する（VoiceFixer の本家は gain をかけない）。

## キャッシュ

`<cacheDir>/sr/<モデルID>/<入力WAVのSHA-256>.wav`

- モデル ID はエンジンごとの固定の文字列 `voicefixer-v1` / `flashsr-v1`（`SrEngine.modelId`）。モデルの置き場所 `<appData>/models/<モデルID>/` も同じ ID で分ける。モデルを作り直したときはこれを変えて、古いキャッシュを使わないようにする。毎回 432MB のハッシュを計算しないための判断。
- 入力のハッシュをキーにするので、言語（STREAM）が違っても同じ音声なら再利用できる。
- 現行の「ビルドが成功したらキャッシュを消す」動作はやめる。削除は、設定画面の「キャッシュを削除」ボタンで行う。最初からやり直すためのボタンなので、高音質化の結果（全エンジン）、失敗したビルドの作業フォルダ、モデルの書きかけ（`*.part`）、出力フォルダとダウンロードフォルダの `sr_input.zip` / `sr_output*.zip`（Colab の `manifest.json` を持つものだけ）を消す。ダウンロード済みのモデルは途中成果物ではなく、再取得が重いので残す。Google Drive モードで Drive に残したファイルはアプリから消せない。
- 設定の「ダウンロード済みモデル」では、確認後に選んだモデルのフォルダだけを削除する。ほかのモデル、音声キャッシュ、作成済みの MPQ は残す。次にそのモデルを使うローカルビルドの開始時に再ダウンロードする。
- Colab の途中結果も `WORK/out/<モデルID>/<入力WAVのSHA-256>.wav` に分ける。旧形式の `WORK/out/<ハッシュ>.wav` はモデルを判別できないため再利用しない。ビルドログにはモデル ID、新規変換数、キャッシュ使用数、元のままの件数を表示する。
- モデル ID と入力の内容が一致する場合にキャッシュを再利用する。そのため、ビルド開始時の「中断データが見つかりました（続きから再開／最初からやり直す）」ダイアログは廃止する。中断したビルドは、もう一度ビルドすれば終わったところから自動で続く。

## Colab 連携

Colab には外部のアプリからノートブックを実行する公開 API がない。そのため、ブラウザでの操作（セルの実行と zip の受け渡し）はユーザーが行い、アプリはダイアログで次にやることを示す。

1. 「Colab で高音質化してビルド」を押すと、ダイアログを出さずにまず書き出す（ビルドと同じ進捗表示とキャンセル）。抽出と WAV 変換だけを行い、まだキャッシュにない音声を出力フォルダの `sr_input.zip` に書き出す。送る音声が 0 件なら zip は作らず（前の zip は消す）、そのままビルドする。 出力フォルダに選択中のモデルと入力フォルダに対応する `sr_input.zip` があれば、書き出しを省いてダイアログを開く。取り込み用 ZIP が見つかっているときは取り込み画面から始める。
2. 書き出しが終わると Colab を自動で開き、ダイアログを表示する（手順は「Colab で変換する」「結果を取り込んでビルド」の 2 つ）。ダイアログの「Colab を開く」でも開ける。ダイアログを閉じても、ビルドボタンから再開できる。メイン画面の設定アイコンの隣にある「Colab を開く」からは、キャッシュの状態に関係なく起動できる。起動先は `ColabExchange.notebookRef` で固定する。ノートブック更新時は GitHub に公開してからこのコミット SHA を更新する。開発時は `--dart-define=COLAB_NOTEBOOK_REF=<ブランチ名>` で切り替えられる。
3. ノートブックは、zip の `manifest.json` のモデル ID からエンジンを決める（ノートブックに選択欄は置かない）。そのため、アップロードを最初のセルで行う。`onnxruntime-gpu`（アプリと同じ 1.23.2）と、アプリと同じ ONNX モデルを Releases から取得し（SHA-256 を検証）、`pipeline.py` と同じ処理を GPU で実行して `sr_output.zip` を返す。FlashSR はノートブックに固定した検証済みのコミットから `tools/flashsr_onnx/*.py` を取得する。ZIP の `codeRef` はアプリが開くノートブックの版を示す。FlashSR では4 つのセッションを GPU に載せたままにする。`USE_DRIVE` をオンにすると Google Drive 上で入出力し、処理済みのファイルも Drive に残るので、接続が切れても続きから再開できる。
4. アプリのウィンドウがアクティブに戻ったとき、ダウンロードフォルダと出力フォルダから `sr_input.zip` より新しい `sr_output*.zip` を探し、見つかれば「取り込んでビルド」を出す（見つからなければファイルを選ばせる）。`sr_input.zip` も `sr_output*.zip` も、いま選んでいるエンジンのモデル ID のものだけを数える。エンジンを切り替えた後は、前のエンジンで書き出したファイルを無視して書き出しからやり直させる（ファイル名にはエンジンを入れない。Drive モードのノートブックが `sr_input.zip` という名前で探すため）。取り込みでは `manifest.json` のモデル ID が一致すること、各ファイルが 44.1kHz の WAV であることを確認してから、キャッシュに入れ、そのままビルドする。

進捗バーは書き出し、Colab での変換と取り込み、MPQ ビルドを通した進捗を表示する。Colab で実行中の進捗はブラウザで確認でき、アプリは取り込み済みの件数を反映する。ローカル実行では、高音質化に進捗の大部分を割り当て、VoiceFixer はファイル内の進み具合、FlashSR は工程ごとの処理済みの窓数を反映する。

zip の中身は、入力も出力も `manifest.json` と `wav/<入力 WAV の SHA-256>.wav`。ファイル名がそのままキャッシュのキーになる。同じ音声が複数の STREAM にあっても 1 回だけ送る。

```json
{"appVersion":"1.1.0","codeRef":"c371ea2bd3f4b0c8fcf758f3c92c6bfa43c90f6a","modelId":"voicefixer-v1","files":[{"name":"J0079.WAV","sha256":"..."}]}
```

- 確認済み: ノートブックをローカルの CPU で実行した結果は、`pipeline.py` の出力と 16bit で完全に一致した（30 秒を超えるファイルを含む 3 ファイル）。アプリはその `sr_output.zip` を正しくインポートできた。
- 確認済み: Colab の無料 GPU（T4）で STREAM5 の 714 ファイルを 38 分（約 3.2 秒/ファイル。ローカルの M4 CPU の約 1.6 倍速）で処理した。取り込んだ 732 ファイルはキャッシュと完全に一致し、ビルドした MPQ の MP3 は 44.1kHz で、6kHz より上にも成分がある（元の 11kHz にはない帯域）。
- Colab で GPU を使うために必要だった対処（ノートブックに入れてある）:
  - cuDNN を 9.8 に固定する。Colab に入っている新しい cuDNN（9.27）では、ボコーダの畳み込みが `CUDNN_FE HEURISTIC_QUERY_FAILED` で失敗する。ONNX Runtime 1.23 は cuDNN 9.8 向けにビルドされている。
  - `disable_fallback()` を指定し、GPU で失敗したら止める。指定しないと黙って CPU で続け、数時間かかる。開始時に 35 秒のノイズで GPU の動作を確かめる。
  - CUDA のメモリを、要求された分だけ確保し（`kSameAsRequested`）、実行ごとに返す（arena shrinkage）。ファイルごとに長さが違うため、返さないと 150 ファイル目あたりで T4 のメモリが尽きる。
  - セットアップのセルを再実行したときは、前のセッションを先に解放する（しないと `CUBLAS_STATUS_ALLOC_FAILED`）。

## 検討した代替案

| 案 | 却下理由 |
|---|---|
| ユーザーが用意した Python 環境でエンジンを動かす | 環境構築のハードルが高い（今回の目的） |
| `uv` で Python 環境を自動構築する | PyTorch で数 GB になる。ARM64 版 Windows で動くかが不確実 |
| PyInstaller でまとめた実行ファイルを配布する | 6 つの OS・CPU の組み合わせごとに、GB 単位のファイルをビルドする必要がある |
| リサンプリングをアプリ側で行う（既存の Lanczos(a=5)） | 聴き比べで soxr_hq より劣った。LSD も約 7dB 違う |
| libsoxr を FFI で同梱する | 4 倍の変換は FIR 1 本で完全に再現できる（SNR 131dB）ので不要 |
| VoiceFixer の出力をそのまま使う | 低域まで作り直されるので、子音やアタックが欠けて聞き取れなくなる箇所がある（J0128 では、子音帯域が悪い方から 10% の区間で -21.9dB） |
| 雑音除去部を外す | 子音の欠落は改善しなかった（欠落は UNet とボコーダで起きている） |
| 30 秒ごとに単純に分割する（本家方式） | 切れ目の前後で LSD 10〜12dB の段差が出る。言葉なのでクロスフェードでもごまかせない |
| 無音の位置で切り、区間ごとに全体を推論する | GRU がファイル全体を見ているため、区間が短くなるほど音色が全体処理からずれる |
| 分割せずにファイル全体を一度に推論する | 95 秒のファイルでメモリが 6.9GB 必要になる |
| Colab でサーバを立て、トンネル経由で呼ぶ | 無料枠の利用規約に抵触するおそれがある。トンネルのトークン管理も必要 |

## やらないこと

- AudioSR の継続サポート（コードと設定キーは削除する）
- VoiceFixer の mode 1（高域除去の前処理）と mode 2（train モード）
- 超解像結果のプレビュー再生や A/B 比較 UI

## 残っている課題

- 処理時間の短縮: FP16 化や量子化の効果と、音質への影響を確認する。ボコーダが処理時間の 78% を占める
- Windows と Linux の実機で速度とメモリを計測する（現在の数値は M4 の macOS のみ。ONNX Runtime の同梱と推論は CI の e2e で 3 OS とも確認済み）

---

## FlashSR（検証中）

**状況（2026-11-30）**: ONNX 化は済んだ（4 グラフ、いずれも PyTorch と一致）。聴き比べで **VoiceFixer V2 より明確に高音質、つなぎ目も気にならない** とユーザーが判断した。高域の「シュワシュワ」は、元の音源の雑音の量に応じて 8kHz より上を 0〜−6dB 下げる後処理で解決した（下の「高域のシュワシュワ」）。**採用が決まり、次はアプリへの組み込みの準備**。Mac は MLX で 4 段階とも PyTorch と一致し、1 窓約 4.1 秒（下の「Mac: MLX」）。
**方針**: 検証（ONNX 化・数値一致・長尺の分割・音質・速度）を先に行い、ユーザーの聴き比べで採用を決める。採用したら `sr.engine = flashsr` として、VoiceFixer と同じ仕組み（ローカル推論＋Colab、Releases 配布、キャッシュ）に追加する。
作業ブランチは `feature/flashsr`（`feature/voicefixer-onnx` から分岐。PR #13 は未マージ）。

### ユーザーが決めたこと

- **ローカル実行に対応する。Colab 専用にはしない**。
- **（2026-11-30 更新）FlashSR のローカル実行は、GPU で動かせる環境に限る**。macOS は Apple シリコンのみ、Windows と Linux は GPU が使えるときのみ選べる。それ以外の環境では FlashSR は Colab で使う（VoiceFixer のローカル実行はこれまでどおり CPU で全環境）。CPU で 1 言語 10 時間前後かかるため。
  - 実行中に GPU が失敗したときは CPU に切り替えず、エラーで止めて理由と Colab の案内を出す。
- **Mac は最初から MLX で実行する**（CoreML は試さない）。Windows は DirectML、Linux は CUDA で ONNX を使う。
- **Flutter は 3.50.1 以上にする**。ユーザーが別のブランチで行う。

| OS | 実行プロバイダ | 必要なもの |
|---|---|---|
| macOS（Apple シリコンのみ） | MLX（ONNX ではなく MLX 用に変換した重みを使う。検証前） | なし（Intel Mac では FlashSR をローカルで選べない） |
| Windows x64 / arm64 | DirectML（GPU のメーカーを問わない） | なし。同梱する ORT を DirectML 版（NuGet `Microsoft.ML.OnnxRuntime.DirectML` と `DirectML.dll`）に替える |
| Linux x64 | CUDA（NVIDIA のみ） | 利用者が CUDA 12 と cuDNN 9 を自分で入れておく。アプリが検出したときだけ、GPU 版 ORT（`onnxruntime-linux-x64-gpu-1.23.2.tgz`、229MB）をモデルと同じ方法でダウンロードする（ユーザーが選択） |

- 同じ仕組みで VoiceFixer の後段も GPU で動くか試す（前段は可変長なので CPU のまま）。

### ライセンス

作者が [issue #1](https://github.com/jakeoneijk/FlashSR_Inference/issues/1) のコメント（2026-10-20）で回答している: コードは MIT、重みは Apache 2.0。流用部分は元のライセンスのまま（Diffusers は Apache 2.0、AudioSR と BigVGAN は MIT）。再配布できる。リポジトリにも Hugging Face にも LICENSE ファイルはまだないので、アプリのライセンス画面ではこの回答へのリンクを添える。

### モデルの構造（公式実装を読んで分かったこと）

- 公式: [jakeoneijk/FlashSR_Inference](https://github.com/jakeoneijk/FlashSR_Inference)（コミット `2292814`）、重みは Hugging Face の `jakeoneijk/FlashSR_weights`（データセット）。
  | ファイル | サイズ | SHA-256 |
  |---|---|---|
  | `student_ldm.pth` | 1.03GB | `f5c373b8…34ff3` |
  | `sr_vocoder.pth` | 0.63GB | `3c3f030a…c0af3` |
  | `vae.pth` | 1.66GB | `7dbbea1f…c4e09` |

  重みの中身はテンソルだけ（pickle を実行せずに確認した）。ただし CUDA 上で保存されているので、CPU では `map_location='cpu'` を付けて読む。
- パラメータは 638M（VAE 223M / UNet 258M / ボコーダ 157M。第三者の MLX 版の説明による）。ONNX にすると FP32 で約 2.5GB、FP16 で約 1.3GB になる見込み。`vae.pth` には FlashSR では使わない AudioSR の HiFi-GAN ボコーダ（`autoencoder.vocoder`）も入っているので、変換時に捨てる。
- 入出力は 48kHz で、1 回に 245760 サンプル（5.12 秒）だけ処理する。
- 処理の流れ（`FlashSR/FlashSR.py`、`VAEWrapper.py`、`DiffusersWrapper.infer`）:
  1. 波形の正規化: 平均を引き、最大振幅で割って 0.5 倍する（`normalize_wav`）。
  2. mel（nfft 2048、hop 480、256 bin、20Hz〜24kHz）を作り、VAE でエンコードして `z` を得る。公式は `posterior.sample()`（乱数あり）に `scale_factor_z = 0.3342` を掛ける。
  3. UNet を 1 回だけ実行する。入力は `concat([x_T, z])`。v-prediction、cosine スケジュールで、t = 999（trailing spacing）。CFG はなし（`cfg_scale=None`）。DPMSolver の 1 ステップは `x0 = sqrt(ᾱ)·x_T − sqrt(1−ᾱ)·v`（ᾱ = 2.4e-9）と同じ（公式のスケジューラとの差は最大 5e-7）。
  4. VAE でデコードして mel にし、SRVocoder（BigVGAN 系、upsample 10·6·2·2·2）に通す。SRVocoder は正規化済みの入力波形も受け取る。最後に正規化を元に戻す。
  5. `lowpass_input=True` にすると、入力のカットオフを自動で検出し、チェビシェフ 8 次のローパスをかけてから処理する（scipy、グラフの外）。
- 窓全体を見るアテンションが、UNet だけでなく VAE のエンコーダとデコーダ（中間層の `mid.attn_1`）にもある。窓の外の影響を受けないのはボコーダだけ。
- 乱数が 2 か所にある（VAE の `sample()` と初期ノイズ `x_T`）。VAE は平均値（`mode()`）を使う（`sample()` との差は出力で SNR 71dB）。初期ノイズは結果を大きく変える（シードを変えると 6kHz 以上の SNR が 0.7dB、つまり高域は別物になる）ので、固定シードで、ファイル内の位置ごとに決まるノイズにする。

### ONNX 化（済み）

`scripts/export.py <encoder|unet|decoder|vocoder>` で 1 プロセス 1 グラフずつ作る。形状はすべて 1 窓（512 フレーム = 245760 サンプル）に固定（CoreML 向け、また分割方式もこの形で足りる）。

| グラフ | 入力 → 出力 | サイズ | CPU（M4、1 窓） | PyTorch との SNR |
|---|---|---|---|---|
| `fsr_encoder.onnx` | 正規化済み 48kHz 波形 [1,245760] → `z` [1,16,64,32] | 378MB | 2.1 秒 | 71dB |
| `fsr_unet.onnx` | `z`、`noise` → `x0`（1 ステップを式に展開） | 1034MB | 0.35 秒 | 120dB |
| `fsr_decoder.onnx` | `x0` → 高解像度 log-mel [1,256,512] | 534MB | 4.4 秒 | 109dB |
| `fsr_vocoder.onnx` | mel、正規化済み波形 → 正規化済み 48kHz 波形 | 535MB | 12.2 秒 | 123dB |

- 計 2.48GB（FP32）。5.12 秒あたり CPU で約 19 秒（実時間の約 3.7 倍）。分割の重なりを含めると約 5 倍で、STREAM5（約 2 時間）は CPU だけだと 10 時間前後かかる見込み。
- mel は STFT 演算子を使わず、窓付き DFT 基底の Conv1d で計算する（`MelFrontEnd`）。
- 変換時の書き換え（数値は同じ）:
  - ボコーダのアンチエイリアス用フィルタ（`alias_free_torch`）は `filter.expand(C)` の重みを使うので変換できない。チャネルをバッチに畳んで 1 チャネルのフィルタで畳み込む形にした。
  - 2 倍アップサンプル（ストライド 2 の ConvTranspose）は ORT で非常に遅い（ボコーダの時間の 64%、19 秒）。2 位相のポリフェーズ Conv1d に書き換えて、ボコーダが 31 秒から 12 秒になった。
  - UNet のアテンションブロックは学習用のグラディエント・チェックポイント（autograd.Function）を通るので、外してから変換する。
  - ボコーダの weight norm は外してから変換する（627MB → 535MB）。

### 長いファイルの分割（決定）

1. 11025Hz → 48kHz（Kaiser 窓 sinc、下の「リサンプル」）にし、ファイル全体の平均とピークで正規化する。
2. エンコーダ → UNet → デコーダを 512 フレームの窓ごとに実行する。窓は 384 フレームずつずらし、各窓の中央 384 フレームの mel だけを使う（前後 64 フレームは文脈として捨てる）。つなぐのは mel で、波形はつながない。ファイルの前後は 0 で埋める。
3. ボコーダ（畳み込みだけ）を、つないだ mel に 512 フレームの窓で、中央 480 フレームを使ってかける。文脈が 16 フレームあれば全体処理と完全に一致する（8 フレームで 127dB）。
4. 正規化を戻す。

- 隣り合う窓の mel の差（log-mel の絶対差）は、窓の端から 32 フレームより内側で一定の下限（低域 0.08、高域 0.19）になり、文脈を延ばしても減らない（アテンションが窓全体を見るため）。このため文脈は 64 フレームにした（計算量 1.33 倍）。
- 初期ノイズはファイル全体ぶんを 1 回で作り、窓ごとにその位置を切り出す。重なる窓が同じ場所で同じノイズを見るようにするため。乱数は「初期ノイズ」の節。
- ピークメモリは、1 プロセスで 1 セッションずつ作って解放する方式で 3.7GB（`enable_cpu_mem_arena = False`）。
- 実装は `scripts/pipeline.py` の `restore()`。

### リサンプル（決定: Kaiser 窓 sinc を Dart で実装）

11025→48000 と 48000→44100 は、有理比のポリフェーズ FIR（Kaiser 窓 sinc、阻止域 100dB、通過域は低い方のナイキストの 0.913 まで）で行う。`lib/services/super_resolution/flashsr_dsp.dart` の `KaiserResampler`。Colab は同じ処理の numpy 版 `tools/flashsr_onnx/resample.py` を使う（Dart とビット単位で一致）。

| | soxr HQ との SNR | 11025→48000 のイメージ（5.6kHz 以上） | 48000→44100 の 19.5kHz の利得 |
|---|---|---|---|
| soxr HQ | — | −138dB | −0.01dB |
| Kaiser（採用） | 58〜61dB | −123dB | 0.00dB |
| アプリ既存の Lanczos（a=5、`wav_utils.dart`） | 32〜36dB | −36dB | −0.55dB（折り返しは −3dB） |

- Lanczos は 11025→48000 でイメージが −36dB 残り、FlashSR がそれを入力の高域として扱うので使わない。ダウンサンプルでもカットオフを下げないので折り返す。
- FlashSR の出力は、入力のわずかな差でも 5kHz 以上の細部が変わる（soxr と Kaiser で 5kHz 以上の SNR 11〜17dB、0〜5kHz は 50dB）。帯域ごとのレベルの差は 0.06dB 以下で、シードを変えたときの違い（数 dB 単位の細部が別物になる）より小さい。
- 速さ: J0079（8.9 秒）の 11025→48000 が 0.11 秒。2 時間分で約 1.5 分。

### 初期ノイズ（決定: 位置から計算する乱数）

`noise(seed, t, c, f)` = SplitMix64((seed << 48) | ((t + 2^20)·16 + c)·32 + f) を 32 ビットずつに分け、Box-Muller で正規分布にする（t は潜在フレームの絶対位置）。`flashSrNoise`（Dart）と `tools/flashsr_onnx/noise.py`（Colab）がビット単位で一致する。どの窓から見ても同じ位置は同じ値になる。

- 統計: 204 万個で平均 0.0000、標準偏差 0.9998、KS 検定 p=0.42、隣り合う値の相関 0.003 以下。
- FlashSR の出力への影響: J0079 でシード 8 個ずつ比べ、帯域ごとの平均レベルは numpy の `default_rng` と 0.06〜0.34dB の差（シードによるばらつきは 1〜2dB）。
- シードは 0 で固定。

### ピーク超え（決定: ファイルごとの正規化）

処理の全体（FlashSR → 低域の差し替え → シェルフ → 44.1kHz）を通すと、元が 0.99 前後まで振れているファイルのピークが 1.05〜1.25 になる。FlashSR が足した高域が、元のピークに上乗せされるため。6 ファイル中 4 ファイルが 1 を超えた（`scripts/peaks.py`、聴き比べは `listen/peaks/`）。

**決定（2026-11-30、ユーザーが聴いて判断）**: A。最後（44.1kHz にした後）にピークが 0.97 を超えたら、ファイル全体を 0.97 に合わせて下げる。聴いた差はほとんどなく、A の方がやや聞きやすかった。

| ファイル | 元のピーク | 処理後のピーク | A. 正規化で下がる音量 | B. リミッタとの音量差（発話部分の RMS） |
|---|---|---|---|---|
| J0215 | 0.99 | 1.18 | −1.73dB | +1.46dB |
| J0079 | 0.98 | 1.05 | −0.66dB | +0.57dB |
| J0125 | 0.99 | 1.21 | −1.93dB | +1.66dB |
| J0128 | 1.00 | 1.25 | −2.17dB | +1.98dB |
| en_11k / ja_11k | 0.71 / 0.30 | 0.72 / 0.30 | 変化なし | 変化なし |

| 案 | 内容 | 問題 |
|---|---|---|
| A. ファイルごとの正規化 | ピークが 0.97 になるようにファイル全体を下げる | 超えたファイルだけ最大 2.2dB 小さくなり、ファイル間で音量がそろわない |
| B. 先読みリミッタ | ピークの前後だけ音量を下げる（5ms 先読み、80ms で戻す。波形はつながない） | 大きな声の直後に音量が一瞬下がる（ポンピング）が聞こえる可能性 |
| ハードクリップ（候補外） | 1 を超えた分を切る | 歪む |

### Dart への移植（1 と 2 済み、2026-11-30）

仕様は `tools/flashsr_onnx/pipeline.py` の `restore()`（後処理まで含めた 1 関数）。Dart は `lib/services/super_resolution/flash_sr.dart` の `FlashSr`。モデルは `FlashSrStageModel`（MLX は `FlashSrMlxStage`、ONNX は `lib/services/onnx/flash_sr_onnx.dart`）として差し替える。

- 処理は段階ごと: 全ファイルのエンコーダ → 全ファイルの UNet → … の順に回し、モデルは常に 1 つだけ読む。窓ごとの中間結果（z、x0、つないだ mel）は作業フォルダに置き、次の段階が使ったら消す。止めても続きから再開できる。
- 中止は窓ごとに確かめる（`isCancelled`）。モデルは `finally` で解放する（MLX は Isolate を kill すると解放されないため）。
- 出力は入力のちょうど 4 倍の長さにそろえる（2 回のリサンプルで ±1 ずれるため。VoiceFixer と同じ）。
- 後処理の順: 正規化を戻す → 低域の差し替え（48kHz）→ 48→44.1kHz → シェルフ（44.1kHz で設計）→ ピークが 0.97 を超えたら正規化。

| 比べたもの（J0215、J0079） | 結果 |
|---|---|
| Dart（ONNX CPU）と Python（ONNX CPU） | z・x0・つないだ mel はビット一致。48kHz の出力 146〜149dB、最終出力 139〜146dB |
| Dart（MLX）と Python（ONNX CPU） | mel 61〜66dB、最終出力 61〜65dB。帯域ごとのレベル差 0.00dB、5kHz 以上の SNR 37〜52dB（シードの違いより十分小さい） |
| 後処理のフィルタ（firwin・firwin2・FFT 畳み込み・floor_db） | scipy と 1e-13 以内 |

- MLX で J0215 と J0079（計 10.7 秒）が 20 秒（モデルの読み込み約 6 秒を含む）。STREAM5（732 ファイル、平均 9.8 秒）は約 2.5 時間の見込み（短いファイルも最低 1 窓かかるため、連続音声の見積もり 2 時間より長い）。
- 動作確認用 CLI: `fvm dart run tool/flashsr_cli.dart <onnx|mlx> <モデル> <作業> <出力> <wav>...`（中間結果を残す）。

### アプリへの組み込み（3a 済み、2026-11-30）

Mac（MLX）と Colab の分。Windows（DirectML）と Linux（CUDA）は 3b で行い、それまでは FlashSR を Colab でだけ選べる。

2026-12-01: Apple Silicon の Mac（macOS 27）で、アプリから Release のモデルをダウンロードし、ローカルでの FlashSR の高音質化からビルドまで最後まで通ることを確認した。

- エンジンは `SrEngine`（`lib/services/super_resolution/sr_engine.dart`）。モデル ID、Release の URL、この OS でダウンロードするファイル、アプリ内で実行できるか（`runsLocally`）を持つ。
  - 実行できるかは起動時に 1 回だけ調べる。CPU は `Abi.current()`（Rosetta 上の x64 は対象外）、macOS のバージョンは device_info_plus の `majorVersion`。`Platform.operatingSystemVersion` はアプリ内では「バージョン27.2.1（ビルド…）」のように表示言語に合わせた文字列になるので使わない（英語前提で解析して、日本語環境の Mac を非対応と判定する不具合があった）。
- `SuperResolutionService` は選択中のエンジンで、モデルとキャッシュのフォルダを切り替える。FlashSR は別の Isolate で `FlashSr` を MLX で実行し、作業フォルダは `<キャッシュ>/work/<入力の SHA-256>/`。
  - 中止は、ネイティブのフラグ（`calloc` した Int32）を立てて、ワーカーが窓の切れ目でモデルを解放して終わるのを待つ（Isolate は kill しない）。次のビルドで作業フォルダから続ける。7 日以上触られていない他の入力の作業フォルダは、次の実行の最初に消す。
  - 進み具合は段階ごと（`SuperResolutionStageProgress`）。ビルドのログに段階の開始を出し、画面には「FlashSR unet 120/300」のように出す。
- ダウンロード: `model-data-flashsr-1` から重み 3 つ（`vae`、`ldm`、`voc.safetensors`、計 2.55GB）と、`mlx-abi<ABI 版>/` に dylib と metallib。dylib は ABI 版ごとのフォルダに置くので、ABI が変わったアプリ更新では入れ直しになる。置いてある dylib と metallib は、ローカルで `build.sh` を使ってビルドしたもの（macOS 14 以上が対象、arm64）。開発中は、dylib を直したら Release の同じ名前のファイルを置き換え、`sr_engine.dart` の SHA-256 も書き換える（古いアプリのダウンロードは SHA-256 が合わずに失敗する）。
- 製品版の Mac アプリはアドホック署名で、Hardened Runtime もサンドボックスもないので、ダウンロードした dylib をそのまま読める（ライブラリ検証がかからない）。
- ライセンス画面: FlashSR（issue #1 へのリンクと Apache 2.0 全文）、Diffusers、AudioSR、BigVGAN、speech-swift、MLX と、MLX が同梱する {fmt}、nlohmann/json、metal-cpp。文面は `third_party/flashsr/`。
- Colab（T4、CUDA）: ノートブックを通しで実行し、J0215 と J0079 が Python（CPU）と 61.0dB と 64.6dB で一致した（5kHz 以上は 48.1dB。MLX と同程度）。2 ファイル（10.7 秒）で約 12 秒。
  - ONNX Runtime の最適化 `Pad_Fusion` が、エンコーダの片側だけの Pad を Conv に取り込み、左右で幅の違うパディングの Conv を作る。cuDNN はこれを実行できない（`CUDNN_FE HEURISTIC_QUERY_FAILED`）。FlashSR のセッションでは `Pad_Fusion` を止める（CPU と 95dB で一致）。ほかの 3 段階はそのまま CUDA で動く。3b の CUDA と DirectML でも同じ対処が要る見込み。
  - 4 つのセッションを T4 に載せたままにして動く。
- テスト: 偽のモデルでサービスを通し、段階の順、キャッシュ、作業フォルダの後始末、中止したときにワーカー自身がモデルを解放すること、再実行でエンコーダを飛ばして続くことを確かめる（`test/services/super_resolution_flashsr_test.dart`）。

### Mac: MLX（検証中、4 段階とも一致、Dart から呼べる）

**結論**: speech-swift（Apache 2.0）のモデル部分だけを取り出し、ONNX と同じ入出力の 4 段階として MLX で動かす。分割・ノイズ・後処理は ONNX 版と共通（Dart）。M4 の GPU で 5.12 秒の窓 1 つが約 4.1 秒、窓の重なりを含めて 1 言語約 2 時間の見込み（ONNX の CPU では約 10 時間）。

| 段階 | 時間（M4、FP32） | PyTorch / ONNX との SNR | ピークメモリ |
|---|---|---|---|
| encoder（mel は CPU） | 0.5 秒 | 87.8dB | 3.8GB |
| unet | 0.05 秒 | 120.1dB | 1.3GB |
| decoder | 0.8 秒 | 122.0dB | 4.5GB |
| vocoder | 2.8 秒 | 122.3dB | 3.5GB |

- 取り出したのは `Sources/FlashSR` の `Configuration`、`Mel`、`VAE`、`UNet`、`Vocoder`（speech-swift `8effd8f`）。`mlx-swift` 0.31.6 に直接依存し、speech-swift のほかの依存は持ち込まない。
- speech-swift の `FlashSR.swift` は使わない。ᾱ(999) を式で 2.43e-6 と計算しており、公式（チェックポイントの `__alphas_cumprod[999]` = 2.43e-9）と 1000 倍違う。窓は重ねず、正規化も窓ごと、ノイズは `MLXRandom` で、どれもこちらの設計と合わない。
- 重みは公式（Apache 2.0）から自分で変換する（`convert.py`: weight norm を畳み込み、conv の並びを MLX 形式にし、`nn.Sequential` の名前に `.layers.` を入れる）。aufklarer の MLX 版（CC-BY-NC 表記）は使わない。
- speech-swift のボコーダは、アンチエイリアス FIR を gather で実装していてテンソルが 12 倍に膨らみ、16.6 秒かかった。ずらした区間の足し合わせとポリフェーズに書き換えて 7.6 秒、さらに `compile` で FIR → SnakeBeta → FIR をまとめて 2.8 秒（結果は変わらない）。
- FP16 は速くならず（ボコーダ 2.8 秒のまま）、SNR が 49dB に落ちるので FP32 を使う。
- MLX のキャッシュ上限を 256MB にしないと、decoder が 8GB を超える。
- **制約**: mlx-swift は macOS 14 以上。ビルドには Metal ツールチェーンが要る。`swift build` は Xcode 標準の `metal`（中身のない代用品）を呼んで失敗するので、`TOOLCHAINS=com.apple.dt.toolchain.Metal.<版>` を付けて実行する（xcodebuild はスキームが空になって使えなかった）。CI でも同じ準備が要る。
- 検証環境: `/Volumes/CrucialX6/workspace/flashsr-mlx`（`fsr-stages/` が Swift パッケージ、`fsr-tool stage <段階> …` で 1 段階ずつ実行、`run_stages.sh` で一括して比較）。
- 未確認: ファイル単位の通し処理、配布方法（下記）。

#### Dart FFI からの呼び出し（確認済み）

`FlashSRC`（`@_cdecl` の C ABI、MLX を静的に含む 25MB の dylib、依存はシステムのライブラリだけ）を `DynamicLibrary.open` で読み、4 段階を 1 プロセスで順に実行した。

- 結果は Swift の CLI とビット単位で一致。時間・メモリも同じ（ボコーダの `compile` は既定で有効にした）。
- API: `fsr_set_cache_limit`（最初に呼ぶ。Metal の初期化もここで起きる）、`fsr_create(段階, 重みのフォルダ)`、`fsr_run(入力の配列, 出力)`、`fsr_destroy`、`fsr_tensor_size`。形状は段階ごとに固定。
- MLX のエラーは `withError` で受けて文字列で返す。metallib がない・重みがない場合も、アプリを落とさずエラーになる（`withError` の外で MLX を呼ぶと既定の処理でプロセスが終了するので、C API の関数はすべて包む）。
- ハンドルを作った isolate と別の isolate（別スレッド）から実行しても、結果は同じ。
- MLX は `mlx.metallib` を **dylib と同じフォルダ**（または `Resources/`）か、メインバンドルの `Resources/mlx-swift_Cmlx.bundle` から読む。パスを指定する API や環境変数はない。

#### 配布方法（決定: 重みと一緒にダウンロード）

Flutter のコードアセットは、ビルドのたびに `<名前>.framework` を dylib と `Info.plist` だけで作り直す（3.50.1 でも同じ。`flutter_tools` の `copyNativeCodeAssetsMacOS`）。metallib を dylib の隣に置けないので、dylib と `mlx.metallib` を MLX 用の重みと一緒にモデル用の Release（`model-data-flashsr-1`）に置き、SHA-256 を固定してダウンロードし、絶対パスで開く。

| 案 | 却下理由 |
|---|---|
| コードアセット＋ビルド後に metallib をコピーして署名し直す | Flutter の作るフレームワークを後から書き換えるので壊れやすい。ユニバーサルビルドで arm64 だけのアセットになる |
| mlx-swift を改造して metallib のパスを指定する | フォークを保守し続けることになる |
| Flutter 3.50 の data assets | master チャンネル限定の実験機能。置き場所も `flutter_assets` で、MLX は探さない |

- アプリのビルドと CI は変わらない。Metal ツールチェーンが要るのは dylib を作るときだけ（`.github/workflows/FlashSR_MLX.yml`、手動実行でリリースに上げる。**未実行**）。
- アドホック署名・Hardened Runtime なしのいまのアプリなら読み込める（`HttpClient` で落としたファイルに quarantine 属性は付かないことを確認）。将来公証するなら `com.apple.security.cs.disable-library-validation` が要る。
- dylib・metallib・MLX 用の重みは、まとめて 1 つのモデル ID で版を管理する。読み込み後に `fsr_abi_version` をバインディングの `FSR_ABI_VERSION` と比べ、違えば使わない。
- 読み込み中の dylib を上書きするとプロセスが落ちうるので、版ごとに別のフォルダに置く（ダウンロードは `.part` に書いてから名前を変える。`ModelDownloader` は対応済み）。
- ダウンロードするファイルは OS ごとに分ける（Mac は MLX 用の重みと dylib・metallib、Windows と Linux は ONNX）。どちらも重みは約 2.5GB。
- 対応の判定（Apple Silicon かつ macOS 14 以上。Rosetta 上の x64 も除外）は、ダウンロードの前に行う。

#### リポジトリ内の構成

| パス | 内容 |
|---|---|
| `native/flashsr_mlx/` | Swift パッケージ（`FlashSRModels`、C ABI の `FlashSRC`、検証用 CLI の `fsr-tool`）。`build.sh` で `dist/flashsr-mlx/` に dylib（strip 後 13MB）と `mlx.metallib` を作る |
| `native/flashsr_mlx/include/flashsr_mlx.h` | C ABI。`tool/ffigen_flashsr_mlx.dart` で `lib/src/flashsr_mlx.g.dart` を生成（`DynamicLibraryBindings`） |
| `lib/services/mlx/flashsr_mlx.dart` | 対応の判定、ライブラリを開く（ファイルの存在・ABI の版・Metal の初期化を確認）、段階の実行 |
| `tools/flashsr_mlx/convert.py` | 公式の重みを MLX の形式に変換（`params.json` は `fsr-tool dump` で作り直す） |
| `test/services/mlx/flashsr_mlx_test.dart` | 判定のテスト。`FLASHSR_MLX_DIR` と `FLASHSR_MLX_WEIGHTS` を指定すると GPU で 4 段階を実行する |

### CoreML（使わない）

Mac は MLX を使うことにしたので、CoreML は追わない。経緯: `fsr_vocoder.onnx` を CoreML EP（MLProgram、ComputeUnits ALL）で読み込んだところ、メモリのピークが 48GB に達してプロセスが強制終了された（1479 ノード中 997 ノードが対応、164 区間に分割）。以降の実験は `scripts/guard.py` を通して行っている。

### 聴き比べ（2026-11-30 に判断済み）

**ユーザーの判断**: VoiceFixer V2 より明確に高音質。つなぎ目は気にならない。低域の差し替えあり・なしの差はあまり感じない。高域にシュワシュワした音が入っているのが気になる。
低域の差し替えは、音では差がないので、ピークの正規化で下がる音量が 3dB から 1.5dB 程度に縮むこと（FIR 1 本で済む）を理由に入れる方向。

`/Volumes/CrucialX6/workspace/flashsr-onnx/listen/` に、J0215（1.8 秒）、en_11k、ja_11k、J0079、J0125（20 秒）、J0128（36 秒）を、すべて 44.1kHz で置いた（`scripts/make_listen.py`）。

| 接尾辞 | 内容 |
|---|---|
| `_0_original` | 元の 11kHz を soxr で 44.1kHz にしたもの |
| `_1_voicefixer_v2` | 今のアプリの出力 |
| `_2_flashsr` | FlashSR そのまま（48kHz → soxr で 44.1kHz、ピークが 1 を超えたら正規化） |
| `_3_flashsr_lowsplice` | FlashSR の 4.8kHz 以下を元の音声に差し替えたもの（VoiceFixer V2 と同じ処理） |

- 窓のつなぎ目は 3.2 秒、7.04 秒、10.88 秒…（3.2 + 3.84k 秒）。
- 6kHz 以上のエネルギーの割合は、FlashSR が −15〜−20dB、VoiceFixer V2 が −20〜−28dB。FlashSR のほうが高域が多い。
- FlashSR の出力のピークは最大 1.53 になり、正規化すると音量が最大 3dB 下がる（J0125、J0128）。低域を差し替えると 1.5dB 程度に縮まる。
- `lowpass_input`（公式の入力ローパス）は使っていない。

### 高域のシュワシュワ（ファイルごとのシェルフで解決）

- 20ms ごとの帯域エネルギーを、元の音声の大きさ（無音・小さい音・発話）で分けて VoiceFixer V2 と比べた（`scripts/hiss_stats.py`）。FlashSR は **発話と小さい音の区間で 6〜12kHz が 2〜7dB 多い**。無音の区間ではむしろ少なく、12kHz より上は同程度か少ない。シュワシュワはこの 6〜12kHz の上乗せと見ている。
- アプリの MP3（LAME `-V 4`）は 17kHz より上を切るので、16kHz より上は判断に関係しない。
- `listen/hiss/` に、アプリと同じ MP3（`-V 4`）で次を置いた（`scripts/make_hiss.py`）。J0079 と J0128。
  | 接尾辞 | 内容 |
  |---|---|
  | `_a_voicefixer_v2` | 今のアプリの出力 |
  | `_b_flashsr` | FlashSR そのまま |
  | `_c/_d/_e_flashsr_shelf-3/-6/-9dB` | 6kHz から 8kHz にかけて下げ、8kHz より上を −3/−6/−9dB にしたもの（直線位相 FIR、遅延は補正済み） |
  | `_f_upstream_first5s`（J0079 のみ） | 公式実装の出力（先頭 5.12 秒、分割なし）。同じ音があればモデル由来で、こちらの分割や正規化の問題ではない |
- **ユーザーの判断（2026-11-30）**: 元の音でかなり変わる。J0079 は何もしなくても気にならず、下げるほど歯擦音が減る。J0128 は元の音源の雑音が強調され、−6dB まで下げれば気にならない。→ 一律のカットでは両立しない。
- 元の音源の雑音の量を、静かな 20% のフレームの 3〜5.4kHz の大きさ（発話の大きさが基準）で測ると、J0079 が −74dB、J0128 が −61dB で分かれる（`scripts/noise_floor.py`）。
- **案: ファイルごとにカット量を決める**。−72dB 以下は 0dB、−60dB 以上は −6dB、その間は直線で決め、ファイル全体に同じフィルタを 1 本かける（時間で変えない）。`listen/hiss_auto/` に 6 ファイル分を置いた（`scripts/make_hiss_auto.py`）。決まった量は J0079 0、J0128 −5.5、J0125 −3.7、J0215 −6.0、ja_11k −2.7、en_11k 0dB。**ユーザーの聴き比べで採用（2026-11-30）**。境目の −72/−60dB は 2 ファイルから決めた値なので、STREAM5 全体で量の分布を見て、外れたファイルを聴いて確かめる。
  | 却下した案 | 理由 |
  |---|---|
  | 一律 −3dB | J0079 の歯擦音が減り、J0128 の雑音はまだ残る |
  | 時間ごとに高域を下げる（雑音の区間だけ） | 言葉の途中で音色が変わる。クロスフェードと同じ理由で避ける |
  | FlashSR の前に雑音除去を入れる | モデルが 1 つ増える。まずは後処理で足りるかを見る |

### 検証環境

`/Volumes/CrucialX6/workspace/flashsr-onnx`（リポジトリの外）

| パス | 内容 |
|---|---|
| `upstream/` | 公式リポジトリの clone（venv に `pip install -e` 済み） |
| `weights/` | 重み 3 ファイルと、コンポーネントごとに分けた `split/*.safetensors`（`scripts/split_weights.py`。未使用のボコーダは除いた） |
| `onnx/` | 4 つの ONNX グラフ |
| `.venv/` | Python 3.11、torch 2.15、onnxruntime 1.23.2（アプリと同じ）、soxr、librosa、onnx、safetensors |
| `scripts/fsr.py` | コンポーネントを 1 つだけ組み立てて読み込む関数（`load_state_dict(assign=True)` で重みを 2 重に持たない） |
| `scripts/stage.py` | PyTorch で 1 段階ずつ別プロセスで実行し、中間結果を `work/<名前>/*.npy` に置く。公式との一致は SNR 81dB（公式の出力を 16bit で保存したため、これが上限） |
| `scripts/ort_stage.py` | ONNX の 1 グラフを `stage.py` の中間結果で実行して比べる。`ORT_PROFILE=1` で演算子ごとの時間を出す |
| `scripts/pipeline.py` | ONNX でのファイル単位の処理（分割を含む）。Dart と Colab の移植元にする |
| `scripts/exp_split.py` | 分割の実験（`noise`、`overlap`、`voc`） |
| `scripts/make_listen.py` | 聴き比べ用のファイルを作る |
| `scripts/guard.py` | `guard.py <GB> -- <コマンド>`。物理フットプリント（圧縮・スワップを含む）が上限を超えたら子プロセスを止める |
| `scripts/run_torch.py` | 公式の `FlashSR.forward` をそのまま実行する（3 モデルを同時に読むのでメモリを食う。もう使わない） |
| `ref/` | 公式の出力（`J0079_torch_lp0.wav` など）と `stage.py` の出力 |

- テスト音声は VoiceFixer の検証環境の `/Volumes/CrucialX6/workspace/voicefixer-onnx/audio/` を使う。
- 実行は `cd /Volumes/CrucialX6/workspace/flashsr-onnx && .venv/bin/python -I scripts/guard.py 6 -- .venv/bin/python -I scripts/...` の形で行う。`.claude/settings.local.json` に、この形のコマンドを許可するルールを追加してある。この許可がないと、外部のコードを実行するとして止められる。
- マシンは 16GB。モデルを 1 プロセスに 1 つだけ置く方針で、各段階のピークは 4.7GB 以下に収まっている。

### 次にやること

1. ~~採用の判断~~（済み。採用。低域の差し替えは入れる、後処理にファイルごとのシェルフを入れる）
2. ~~ピーク超え~~（決定: ファイルごとの正規化。上）
3. ~~初期ノイズ~~（決定: 位置から計算する乱数。上）
4. ~~リサンプル~~（決定: Kaiser 窓 sinc を Dart で実装。上）
5. ~~Mac（MLX）の配布方法~~（決定: 重みと一緒にダウンロード）。`FlashSR_MLX.yml` を実行して CI でビルドできるか確かめる。DirectML と CUDA は Windows と Linux の実機か CI で確認する。
6. ~~アプリでのメモリ~~（決定: 段階ごとに全ファイルを処理。上の「Dart への移植」）
7. アプリに組み込む。3a（Mac と Colab、設定、ライセンス）は済み（上）。残り:
   - ~~Release~~（2026-12-01、`model-data-flashsr-1` に重み（MLX 3 つ、ONNX 4 つ）と dylib、metallib を置いた。Bubilator88 の `models-v1` と同じく、プレリリースにせず Latest にもしない。公開で Homebrew の更新が動かないよう、`update-homebrew.yml` は `v` で始まるタグだけで動くようにした。アプリのビルド用ワークフローの同じ条件はまだ main に入っていないため、このときは動いてアプリのファイルを Release に上げた。これは消した）
   - `FlashSR_MLX.yml` を実行し、CI でビルドできるか確かめる。
   - 3b: Windows は DirectML、Linux は CUDA の実行プロバイダを入れる（CPU には切り替えず、失敗したらエラー）。`hook/build.dart` で Windows は DirectML 版の ORT を同梱する。
   - ~~変換スクリプト~~（`tools/flashsr_onnx/` に `split_weights.py`、`fsr.py`、`export.py` を入れた。リポジトリのスクリプトで変換したエンコーダは、配布する ONNX と SHA-256 まで一致）

### FlashSR でやらないこと

- 拡散の多ステップ推論（1 ステップだけ）
- 上の表にない実行プロバイダ（ROCm、OpenVINO など）
- CUDA や cuDNN を利用者の代わりにインストールすること
- FlashSR の再学習やファインチューニング
