# 把 `flutter build web` 的产物整理成可发布目录。
#
# 用法（在 flutter-app 下，用 pwsh 跑）：
#   pwsh -File tool\prepare_web_deploy.ps1
#   pwsh -File tool\prepare_web_deploy.ps1 -BaseHref "/app/app_17jrhp9mqyf/"
#
# 做两件事：
#   1. 删掉本构建用不到的渲染器（skwasm / wimp）与 *.symbols，包体 68.8MB → 50.3MB；
#   2. 复制一份 build/web-app 快照，并把 <base href> 改成应用子路径后发布。
#
# build/web 保持 <base href="/"> 供本地 8899 预览；build/web-app 是线上快照。
#
# 注：曾试过用 Service Worker 缓存 main.dart.js / canvaskit.wasm，本地有效，
# 但线上托管会把每个资源 302 到带签名的 CDN 地址，而 SW 脚本本身不允许经过
# 重定向（SecurityError），所以这条路在线上走不通，已撤掉。
param(
  [string]$BaseHref = "/app/app_17jrhp9mqyf/"
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$build = Join-Path $root "build"
$web = Join-Path $build "web"
$snapshot = Join-Path $build "web-app"

if (-not (Test-Path (Join-Path $web "main.dart.js"))) {
  throw "找不到 build/web/main.dart.js：先跑 flutter build web。"
}

# 1. 裁掉用不上的渲染器与符号表（buildConfig 只声明 canvaskit）。
Get-ChildItem -LiteralPath (Join-Path $web "canvaskit") -File |
  Where-Object { $_.Name -like "skwasm*" -or $_.Name -like "wimp*" } |
  Remove-Item -Force
Get-ChildItem -LiteralPath $web -Recurse -Filter "*.symbols" | Remove-Item -Force

# 2. 线上快照：整目录复制后改 base。
if (Test-Path $snapshot) { Remove-Item -LiteralPath $snapshot -Recurse -Force }
Copy-Item -LiteralPath $web -Destination $snapshot -Recurse
$index = Join-Path $snapshot "index.html"
(Get-Content -LiteralPath $index -Raw).Replace('<base href="/">', "<base href=""$BaseHref"">") |
  Set-Content -LiteralPath $index -Encoding utf8

# 3. 发布包限 20MB（2026-12-10）：快照里的全量霞鹜文楷（25.3MB）换成子集
#    （3.5MB，ASCII / 标点 / 全角 / GB2312 汉字 / 假名，见 tool\subset_lyric_wenkai.py）。
#    子集缺的罕用字走 fontFamilyFallback（Noto Serif SC → KaiTi → LightSans）。
#    安卓与本地 build/web 不受影响，仍是全量字体。
$wenkaiSubset = Join-Path $root "assets\fonts\web\LyricWenKai.ttf"
$wenkaiInSnapshot = Join-Path $snapshot "assets\assets\fonts\LyricWenKai.ttf"
if (Test-Path $wenkaiSubset -PathType Leaf) {
  if (-not (Test-Path $wenkaiInSnapshot -PathType Leaf)) {
    throw "快照里找不到 LyricWenKai.ttf（$wenkaiInSnapshot）：pubspec 的 assets 路径变了？"
  }
  Copy-Item -LiteralPath $wenkaiSubset -Destination $wenkaiInSnapshot -Force
} else {
  Write-Warning "缺少文楷 Web 子集（$wenkaiSubset），快照将带着 25MB 全量字体 —— 发布会超 20MB 限制。先跑：python tool\subset_lyric_wenkai.py"
}

$sizeMb = [math]::Round(((Get-ChildItem -LiteralPath $web -Recurse -File | Measure-Object Length -Sum).Sum / 1MB), 1)
Write-Output "build/web 已就绪：$sizeMb MB"
Write-Output "发布快照：$snapshot（base=$BaseHref）"
Write-Output "下一步：cd build\web-app; lark-cli apps +deploy --dir . --app-id app_17jrhp9mqyf"
