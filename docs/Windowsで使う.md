# Windowsで使う

Mac版と同じ画面とデータの形で動くWindows版の、導入の手順と違い。使い方の本文は [使い方.md](使い方.md)、要件の正は [要件定義.md](要件定義.md)。

> 状態: GitHubのWindowsの機械で、ビルド、テスト、起動だけを確かめた。その機械には音の装置が無いため、**録音は実物のPCでまだ一度も試していない**。大事な講演で使う前に、短い録音で必ず確かめる。

## Mac版との違い

| 項目 | Windows版 |
|---|---|
| 録る音 | マイクか、「PCの音すべて」。1つのアプリの音だけを選ぶことはできない |
| 誰の発言か（F17） | 使えない。部品がApple用だけのため |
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
- ファイルを取り込むときは ffmpeg（`winget install Gyan.FFmpeg`）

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
| ふたを閉じると録音が止まる | 録音中はふたを開けておく。防げるのは自動の眠りだけ |
