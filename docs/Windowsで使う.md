# Windowsで使う

Mac版と同じ画面とデータの形で動くWindows版の、導入の手順と違い。使い方の本文は [使い方.md](使い方.md)、要件の正は [要件定義.md](要件定義.md)。

> 状態: GitHubのWindowsの機械で、ビルド、テスト、起動と、仮の音の装置での数秒の録音を確かめた。**実物のPCでは、録音をまだ一度も試していない**。大事な講演で使う前に、短い録音で必ず確かめる。

## Mac版との違い

| 項目 | Windows版 |
|---|---|
| 録る音 | 「1つのアプリの音」の中身が少し違う。下の「1つのアプリの音を録る」を見る |
| 誰の発言か（F17） | Mac版と違う部品とモデルを使う。見分けられるのは8人まで |
| ファイルの取り込み | 音声の形式にかかわらず、ffmpegが要る |
| 状態の表示と終了 | メニューバーの代わりに、画面右下の通知領域のアイコンを使う |
| 文字起こしの速さ | PCのGPU（Vulkan）を使い、無ければCPUで動く。速さは測っていない |
| APIキーの置き場 | キーチェーンの代わりに、Windowsの資格情報マネージャー |

Mac版とデータは共有しない。それぞれのPCの中に、別の記録ができる。

## 要るもの

- 64ビットのWindows 11
- [Visual C++ 再頒布可能パッケージ（x64）](https://learn.microsoft.com/cpp/windows/latest-supported-vc-redist)
- Claude Code。公式のインストーラーで入れてログインする。npmで入れたもの（`claude.cmd`）は使えない
- モデル2つ。Mac版と同じもので、取得の方法は [段階0測定手順.md](段階0測定手順.md) を見る
- 誰の発言かを付けるときは、話者の判定のモデル（約109MB）。取得の方法は下にある
- ファイルを取り込むときは ffmpeg（`winget install Gyan.FFmpeg`）
- YouTubeから文字起こしするときは、ffmpegと yt-dlp（`winget install yt-dlp.yt-dlp`）。yt-dlpは、後からアプリの中で更新できる

## 導入

1. GitHubの「Actions」の「Windows」で、使いたい版の実行を開き、下の「Artifacts」から `Kikigaki-windows` を取得する（GitHubへのログインが要る。90日で消えるので、無ければ新しい実行を選ぶ）
2. 好きな場所に展開する
3. モデルを `C:\Users\（利用者名）\Kikigaki\models` に、次の名前で置く
   - `cohere-transcribe-2.0-Q8_0.gguf`
   - `silero-vad-v6.2-F32.gguf`
4. `Kikigaki.exe` を開く。署名が無いので「WindowsによってPCが保護されました」と出ることがある。自分で取得したものなら「詳細情報」から実行する
5. 通知領域のアイコンを押すと、ブラウザで画面が開く。見えないときは「^」の中にある
6. 点検の画面で「録る音」を選び、音量の棒が動くことを確かめる

終わるときは、アイコンを右クリックして「Kikigakiを終了」を選ぶ。録音中は、止めてよいかを確かめる。

## 誰の発言かを付ける

次を実行して、モデルを取得する。無くても、録音、文字起こし、ノートは動く。

```powershell
curl.exe -fL -o "$HOME\Kikigaki\models\Nemotron-3-Diarization-Q8_0.gguf" https://huggingface.co/handy-computer/Nemotron-3-Diarization-gguf/resolve/dfb4385f5adcd8a108821404b787dbf3835b4590/Nemotron-3-Diarization-Q8_0.gguf
```

取得したものが正しいことを確かめる。`8BB6DBB3DE10C94F2B413E83E0219F6A7C4A86E3A9BE3074E2B46E17B9770028` と出ればよい。

```powershell
(Get-FileHash "$HOME\Kikigaki\models\Nemotron-3-Diarization-Q8_0.gguf").Hash
```

講演が終わると自動で判定する。前に録った講演には、講演の画面の「話者を付ける」で付ける。使っているモデルは [NVIDIAのNemotron 3 Diarization](https://huggingface.co/nvidia/Nemotron-3-Diarization) を変換したもの（OpenMDW License 1.1）。日本語の講演での正しさは、まだ測っていない。

## 1つのアプリの音を録る

「録る音」で「（アプリの名前）の音だけ」を選ぶ。

- 一覧に出るのは、音を扱っているアプリと、開いているZoom。出ないときは、そのアプリで一度音を鳴らしてから、一覧を開き直す
- そのアプリから開いた別のアプリの音も入ることがある
- アプリが終わると警告を出して待ち、また開くと続きを録る

## APIクレジットを先に使う

[使い方.md](使い方.md) の手順でAPIキーを作り、次を実行して、聞かれたら貼り付ける。文字は出ない。

```powershell
cmdkey /generic:kikigaki-anthropic-api-key /user:kikigaki /pass
```

やめるときは次を実行する。

```powershell
cmdkey /delete:kikigaki-anthropic-api-key
```

## 自分で組み立てる

[Swift 6.4系](https://www.swift.org/install/windows/)とVisual Studioのビルドツールを入れ、`apps/kikigaki` で次を実行する。Swift 6.5は、通信の部品がまだ対応していないので使わない。

```powershell
scripts/windows.ps1 test   # ビルドとテスト
scripts/windows.ps1 pack   # windows/build/Kikigaki に組み立てる
```

通信とDBの部品（HummingbirdとGRDB）は、正式な版がまだWindowsでビルドできない。Windowsのときだけ、公開されている修正のコミットに固定して使う。正式な版に取り込まれたら、`Package.swift` の分かれ目を無くす。

## 困ったとき

| 起きること | すること |
|---|---|
| 開いてもすぐ終わる、DLLが無いと出る | Visual C++ 再頒布可能パッケージを入れる |
| 「8787番を使えない」と出る | すでに起動していないか、通知領域を確かめる |
| マイクの音が入らない | 設定の「プライバシーとセキュリティ」の「マイク」で、デスクトップアプリに許可する |
| 「PCの音すべて」で音が入らない | 録りたい音が、Windowsの既定の出力先で鳴っているかを確かめる |
| 録りたいアプリが一覧に無い | そのアプリで音を鳴らしてから開き直す。それでも出なければ「PCの音すべて」を使う |
| 「話者を見分けられませんでした」と出る | モデルの場所と名前を確かめてから、「話者を付ける」を押す |
| ふたを閉じると録音が止まる | 録音中はふたを開けておく。防げるのは自動の眠りだけ |
