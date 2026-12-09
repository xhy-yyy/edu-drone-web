param(
  [switch]$SkipBuild
)

$ErrorActionPreference = "Stop"
$projectRoot = Split-Path -Parent $PSScriptRoot
Set-Location $projectRoot

if (-not $SkipBuild) {
  Write-Host "Building Windows x64 Release..." -ForegroundColor Cyan
  flutter build windows --release
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}

$releaseDir = Join-Path $projectRoot "build\windows\x64\runner\Release"
$exeName = "EDU-Drone.exe"
$releaseExe = Join-Path $releaseDir $exeName
if (-not (Test-Path -LiteralPath $releaseExe -PathType Leaf)) {
  throw "Release executable not found: $releaseExe"
}

$versionLine = Select-String -Path (Join-Path $projectRoot "pubspec.yaml") -Pattern '^version:\s*([^\s+]+)' | Select-Object -First 1
$version = if ($versionLine) { $versionLine.Matches[0].Groups[1].Value } else { "1.1.0" }

$distDir = Join-Path $projectRoot "dist"
$stageDir = Join-Path $distDir "EDU-Drone"
$zipPath = Join-Path $distDir "EDU-Drone-Windows-x64-v$version.zip"

if (Test-Path $stageDir) { Remove-Item -Recurse -Force $stageDir }
if (Test-Path $zipPath) { Remove-Item -Force $zipPath }
New-Item -ItemType Directory -Force -Path $stageDir | Out-Null

Copy-Item -Path (Join-Path $releaseDir "*") -Destination $stageDir -Recurse -Force

$readme = @"
EDU 小飞机 Windows 桌面版 (v$version)

运行方法：
1. 将整个压缩包完整解压到任意目录（不要直接在压缩包内双击运行）。
2. 双击 EDU-Drone\$exeName 启动程序。

运行要求：
- Windows 10 / 11 (64 位)，需具备蓝牙 4.0+ (BLE) 适配器并开启系统蓝牙。
- 需要安装 Microsoft Edge WebView2 Runtime（Windows 11 默认自带；若提示缺失，可前往 https://developer.microsoft.com/microsoft-edge/webview2/ 下载 Evergreen 安装包）。
"@
Set-Content -Path (Join-Path $stageDir "使用说明.txt") -Value $readme -Encoding UTF8

Compress-Archive -Path $stageDir -DestinationPath $zipPath -CompressionLevel Optimal
Remove-Item -Recurse -Force $stageDir

Write-Host "Packaged Windows Release: $zipPath" -ForegroundColor Green
