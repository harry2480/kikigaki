# windows.ps1 で組み立てたアプリを起動し、次を確かめる。
# - Swiftを入れていないPCと同じ条件で起動する
# - 画面と状態を返し、PCの外からはつながらない
# - 公開するフォルダの外のファイルを返さない
# - 終了の操作でアプリが終わる
Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"
$app = Join-Path $PSScriptRoot "..\windows\build\Kikigaki"
$page = "http://127.0.0.1:8787"

if (Get-Process Kikigaki -ErrorAction SilentlyContinue) {
  throw "すでに起動しています。終了してからやり直してください"
}

# 起動しない理由を出す
function Show-Problem {
  Get-ChildItem $app | ForEach-Object { Write-Host "  $($_.Name) $($_.Length)" }
  Get-Process | Where-Object MainWindowTitle |
    ForEach-Object { Write-Host "窓: $($_.ProcessName) $($_.MainWindowTitle)" }
  $running = @(Get-Process Kikigaki -ErrorAction SilentlyContinue)
  Write-Host "動いているもの: $($running.Count)個"
  $running | Stop-Process -Force
  $log = Join-Path $env:TEMP "kikigaki-error.txt"
  $env:Path = "$env:SystemRoot\System32;$env:SystemRoot"
  $direct = Start-Process (Join-Path $app "Kikigaki.exe") "--run" -PassThru -RedirectStandardError $log
  $env:Path = $path
  $null = $direct.Handle
  if ($direct.WaitForExit(10000)) {
    Write-Host ("終了コード: 0x{0:X8}" -f $direct.ExitCode)
  } else {
    Write-Host "10秒たっても動いています。使っているファイル:"
    $direct.Refresh()
    $direct.Modules | ForEach-Object { Write-Host "  $($_.FileName)" }
    Get-NetTCPConnection -OwningProcess $direct.Id -ErrorAction SilentlyContinue |
      ForEach-Object { Write-Host "  受け付け: $($_.LocalAddress):$($_.LocalPort) $($_.State)" }
    $direct | Stop-Process -Force
  }
  Get-Content $log -ErrorAction SilentlyContinue | Select-Object -First 60 | Write-Host
  Get-WinEvent -FilterHashtable @{ LogName = "Application"; Level = 2 } -MaxEvents 5 -ErrorAction SilentlyContinue |
    ForEach-Object { Write-Host $_.Message }
}

$path = $env:Path
$env:Path = "$env:SystemRoot\System32;$env:SystemRoot"
& (Join-Path $app "Kikigaki.exe") | Out-Null
$env:Path = $path

$state = $null
foreach ($attempt in 1..60) {
  try { $state = Invoke-RestMethod "$page/api/state"; break } catch { Start-Sleep -Milliseconds 500 }
}
$process = Get-Process Kikigaki -ErrorAction SilentlyContinue
try {
  if (-not $state) {
    Show-Problem
    throw "起動しません"
  }
  if ($state.host -ne "PC") { throw "呼び名が違います: $($state.host)" }
  if ("system" -notin $state.sources.id) { throw "PCの中の音を選べません" }
  if ((Invoke-WebRequest $page).Content -notmatch "<title>Kikigaki</title>") {
    throw "画面を返しません"
  }
  Invoke-WebRequest "$page/lib/host.js" | Out-Null
  Write-Host "画面と状態を返しました"
  $state.checks | ForEach-Object { Write-Host "  $($_.label): $($_.message)" }

  $addresses = @((Get-NetTCPConnection -LocalPort 8787 -State Listen).LocalAddress | Sort-Object -Unique)
  if ("$addresses" -ne "127.0.0.1") { throw "127.0.0.1以外でも受け付けています: $addresses" }

  $outside = "/%2e%2e%5cKikigaki.exe", "/..%2FKikigaki.exe",
    "/C:%5CWindows%5Cwin.ini", "/C:/Windows/win.ini", "/%5C%5C127.0.0.1%5CC$%5CWindows%5Cwin.ini",
    "/%5CWindows%5Cwin.ini"
  foreach ($target in $outside) {
    $code = & curl.exe -s -o NUL -w "%{http_code}" --path-as-is "$page$target"
    if ($code -notin "400", "403", "404") { throw "外のファイルを返しました($code): $target" }
  }
  Write-Host "公開するフォルダの外は返しませんでした"

  Add-Type -Namespace Kikigaki -Name Window -MemberDefinition @"
[DllImport("user32.dll", CharSet = CharSet.Unicode)]
public static extern System.IntPtr FindWindowW(string type, string title);
[DllImport("user32.dll")]
public static extern bool PostMessageW(System.IntPtr window, uint message, System.IntPtr a, System.IntPtr b);
"@
  $window = [Kikigaki.Window]::FindWindowW("Kikigaki", "Kikigaki")
  if ($window -eq [IntPtr]::Zero) { throw "通知領域のための窓がありません" }
  # 0x0010はWM_CLOSE。メニューの「Kikigakiを終了」と同じ処理をする
  [Kikigaki.Window]::PostMessageW($window, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null
  if (-not $process.WaitForExit(15000)) { throw "終了の操作をしてもアプリが動いています" }
  Write-Host "終了の操作でアプリが終わりました"
} finally {
  if ($process -and -not $process.HasExited) { $process | Stop-Process -Force }
}
