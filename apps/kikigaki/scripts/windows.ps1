# Windowsで、部品をそろえてビルドする。PowerShellで、apps/kikigaki から実行する。
#   scripts/windows.ps1 test   ビルドとテスト
#   scripts/windows.ps1 pack   windows/build/Kikigaki に、配れる形で組み立てる
param(
  [Parameter(Mandatory)][ValidateSet("test", "pack")][string]$Task,
  [string]$Filter = "."
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"
Set-Location (Join-Path $PSScriptRoot "..")
$work = Join-Path $PWD "windows\build"
New-Item -ItemType Directory -Force $work | Out-Null

function Invoke-Checked([scriptblock]$Command) {
  & $Command
  if ($LASTEXITCODE -ne 0) { throw "失敗しました($LASTEXITCODE): $Command" }
}

function Get-Verified([string]$Url, [string]$Hash) {
  $file = Join-Path $work (Split-Path $Url -Leaf)
  if (-not (Test-Path $file)) { Invoke-WebRequest $Url -OutFile $file }
  if ((Get-FileHash $file -Algorithm SHA256).Hash -ne $Hash) {
    Remove-Item $file
    throw "取得したファイルが、決めた版と違います: $file"
  }
  $file
}

# 文字起こしの部品。Windows用の配布物にはヘッダーが無いので、同じ版のMac用から取り出す
$release = "https://github.com/handy-computer/transcribe.cpp/releases/download/v0.6.0"
$native = Join-Path $work "transcribe-native-windows-x86_64-cpu-vulkan"
$include = Join-Path $work "include\CTranscribe"
if (-not (Test-Path $native) -or -not (Test-Path $include)) {
  $archive = Get-Verified "$release/transcribe-native-0.6.0-windows-x86_64-cpu-vulkan.tar.gz" `
    "d30604227513b5b6545544940806379b5d4e2349efd47265d4db6611cdab453f"
  Invoke-Checked { tar -xzf $archive -C $work }
  $headers = Get-Verified "$release/TranscribeCpp.xcframework.zip" `
    "f28118bb9223a5165319fff039af5ba0c8d645b55840ea9644c7d9ca88363ccd"
  $unpacked = Join-Path $work "headers"
  New-Item -ItemType Directory -Force $unpacked, $include | Out-Null
  Invoke-Checked { tar -xf $headers -C $unpacked "*/macos-*/*/Versions/A/Headers/*" }
  Get-ChildItem $unpacked -Recurse -Filter *.h | Copy-Item -Destination $include
}

# リンクに使うファイルを、DLLが持つ名前の一覧から作る
$names = & llvm-readobj --coff-exports (Join-Path $native "transcribe.dll") |
  Select-String "^\s*Name: (transcribe_\w+)" | ForEach-Object { $_.Matches[0].Groups[1].Value }
if (-not $names) { throw "transcribe.dll の中身を読めません" }
$definition = Join-Path $work "transcribe.def"
@("LIBRARY transcribe.dll", "EXPORTS") + $names | Set-Content $definition -Encoding ascii
Invoke-Checked { llvm-lib "/def:$definition" "/out:$work\transcribe.lib" /machine:x64 /nologo }

# DBには、Windowsに入っているSQLiteを使う
$sqlite = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\Lib\*\um\x64\winsqlite3.lib" |
  Select-Object -Last 1
Copy-Item $sqlite.FullName (Join-Path $work "sqlite3.lib")

# リンクするファイルの場所は、-LIBPATHでは「-L」に続く名前と読み違えられるので、-Lで渡す
$flags = @(
  "-Xcc", "-I$PWD\windows\include", "-Xcc", "-I$work\include", "-Xlinker", "-L$work"
)

if ($Task -eq "test") {
  Invoke-Checked { swift build --build-tests @flags }
  # テストのプログラムからもDLLが見えるようにする
  $env:Path = "$native;$env:Path"
  Invoke-Checked { swift test --skip-build --filter $Filter @flags }
  exit 0
}

Invoke-Checked { swift build -c release --product Kikigaki @flags }
$bin = swift build -c release --show-bin-path @flags
$app = Join-Path $work "Kikigaki"
if (Test-Path $app) { Remove-Item -Recurse -Force $app }
New-Item -ItemType Directory $app | Out-Null
Copy-Item (Join-Path $bin "Kikigaki.exe") $app
Copy-Item "Sources\Web\Public" $app -Recurse
Copy-Item (Join-Path $native "*") $app -Recurse
# Swiftが無いPCでも動くように、Swiftの部品も入れる
$runtime = Split-Path (Get-Command swiftCore.dll).Source
Copy-Item (Join-Path $runtime "*.dll") $app
Write-Host "組み立てました: $app"
