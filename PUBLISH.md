# 发布线上版本（doubao-html 网页应用）

- 线上地址：https://xcnmgeke1pja.doubao.link/app/app_17j7001a83g
- 应用 ID：`app_17j7001a83g`（类型 `modern_html`，应用名取自产物目录，暂叫 publish）
- 产物目录：`publish/`（静态站点，不进 git 也无所谓，重新构建即可覆盖）

> 线上同时挂着两个应用：上面这个是 React 版（主站），Flutter Web 版是另一个独立应用，见下半篇「Flutter Web 版」。改一端不影响另一端，别把两套发布命令弄混。

## 重新发布

```powershell
# 1. 构建成可放在任意子路径下的静态包：base 用相对路径，产物写到 publish/
npx vite build --base=./ --outDir publish --emptyOutDir

# 2. 去掉发布用不着的 sourcemap（省 1MB）
#    用 rm --（走可恢复删除的本地运行时）；Remove-Item 在这台机器上会被安全策略拦掉
Get-ChildItem publish\assets\*.js.map | ForEach-Object { rm -- $_.FullName }

# 3. 整目录发布，沿用同一个应用
#    命令现名 +html-publish（旧的 +deploy / --dir 已改成 +html-publish / --path）
#    它**只接受用户身份**：先 `lark-cli auth login` 走一次设备码登录，
#    之后每次发布都要带 --as user（bot 身份会被拒：resolved identity "bot" ... not supported）
Set-Location -LiteralPath publish
lark-cli apps +html-publish --app-id app_17j7001a83g --path . --as user

# 4. 轮询到 finished 才算上线，拿 online_url
lark-cli apps +release-get --app-id app_17j7001a83g --release-id <上一步返回的 release_id> --as user
```

> 设备码登录（代理 / 无人值守时用这个）：
>
> ```powershell
> lark-cli auth login --no-wait --json --domain apps   # 拿 verification_url 与 device_code
> lark-cli auth qrcode <url> -o qr.png                 # 顺手出张二维码给用户扫
> lark-cli auth login --device-code <device_code>       # 用户授权完成后执行这句
> ```
>
> 设备码 10 分钟过期，过期就重跑第一条。


## 中国风「活的山水」：资源只能由 CSS 引用（2026-12-07 治过一次线上没动效）

平台发布时会把 **JS 里**的资源地址改写成不带签名的 CDN 绝对地址
（`https://lf-miaoda-compiled-static.feishucdn.com/app_<id>/<版本>/assets/...`），
浏览器直接 403 + `ERR_BLOCKED_BY_ORB`，图裂掉。

- 树图层（`tree-hill.webp` / `tree-grove.webp`）因此**必须由 CSS 的 `url()` 引用**
  （`src/styles/skin-sangmo.css` 第 20 节），不能走 JS 的 `new URL(..., import.meta.url)`；
  CSS 里的 `url()` 是相对样式表地址的，走应用域名 → 302 换签名地址 → 正常 200。
- 发布前自检：`node tools/sangmo-scene/check-publish-assets.mjs`
  —— 它会确认 CSS 里全是相对地址、JS 里没有树图 / 画稿的绝对引用。
- 树图裂了会触发 `body.is-sangmo-art-fallback` 退回原画（不露补图空白），
  但那样就**一点动效都没有** —— 线上看到「树不摇」先查这个类在不在 body 上。
- Flutter 端（安卓 / Windows / Web）用 `Image.asset` 引同一份
  `flutter-app/assets/sangmo/`，不走这条限制。


## 雾为什么"看不出来"、又为什么"像墨块"（2026-12-07，调了六版才定）

> **已撤掉**（同一天晚些时候，用户「其他的动画效果都不要了」）：这一节记录的全过程
> 只在复盘时有用，雾 / 水那两层在两端的代码里都已经不存在了，别再照它改回去。
> 留下它是因为结论可复用：**这张画上叠任何自己会动的雾都会出问题** —— 淡了看不见，
> 浓了像墨污，改成整块游走又会被认成「按圈走」。在浅纸上做水汽，一条窄路，没有出口。

两轮反馈连着来：「雾在飘吗，感觉看不出来」→「这个雾的效果看上去是黑色的，不自然」。
这两句其实是同一件事的两个极端，中间那条线很窄。

**看不见的那几版，错在白**：这张画稿整体是浅青绿和纸白（山脊、天空、水面亮度 200~245），
白雾（`rgba(255,255,255,0.48)`）压上去只差几个灰阶，实测"有雾/无雾"平均只差 2~4 级，等于不存在。

**看着像墨块那一版，错在浓度和轮廓**：把浓度加到 `rgba(104,128,122,0.5)` 能看见了，
但它在浅纸上成了一块脏灰 —— 而且有两个具体毛病：
1. 纹理是 0 到满的 fBm，一半区域几乎全空、最亮处全满 → 渲染出来是「几块浓灰斑 + 一片空」，
   读成墨污而不是云。现在纹理**压掉动态范围**（`floor/ceil`：0.45~0.84），
   整片都有一层、只有薄厚之差 —— 水汽本来就是这样。
2. 外层软边遮罩实心区给到 38%，轮廓是个看得见的圆盘。收到 18%、96% 才全透明，
   边界一路缓下去，形状只由里面的絮决定。

**「整块雾都在流动」+「不要椭圆轨迹」（第 3、4 轮用户要求）**：之前整团是「走一趟 --dx
就淡出重来」，30 秒才挪 200 像素（约 7px/s），肉眼看就是钉住不动。中途试过绕椭圆走闭环，
速度对了，但**走两圈就被看出是「按圈走」**——雾不会按轨迹运动。现在的做法：

- 整团（连那圈软边）走**一串不规则节点**：7 个关键帧，方向和幅度都不等
  （15%、31%、13%、−9%、−16%、−5%……），`linear` 匀速走过，周期 34~42 秒，首尾回到原点。
  **别用 `alternate + ease-in-out`**：两端速度降到零，实测三秒整团只挪 2 像素。
  也**别用 `ease-in-out`**：七个节点就是七次「停一下」，比匀速更假。
- 再叠一条**纵向的独立位移**：`translate` 是 CSS 独立变换属性，和 `transform` 各动各的、
  互不覆盖，所以能同时跑两条不同周期的动画（`sangmo-mist-lift`，周期是横移的 1.9 倍）。
  两层合成出来的路径不成形，才是「没头苍蝇」而不是「钟摆」。
- 内部两层絮也各加一条纵向慢摆（veil 27s / wisp 41s，与各自的横移 12s / 20s 不通约），
  所以看不见循环。
- **不要再给遮罩单独加位移动画（roam）**：遮罩一挪就得放大（mask-size 136%）才不露边，
  放大后径向渐变的透明落点被推出元素边界，屏幕上出现一块**看得见的矩形硬边**（踩过）。
  整团带软边一起走，边界自然跟着动。

定下来的配比（改任一处都要重跑 `probe_pure_mist.py` 复核）：
- 浓度 `--sangmo-mist-tone: rgba(112,132,137,0.31)`（冷灰蓝，不是墨绿）；
  纹理压到 0.52~0.78 —— 最强只暗 27 级（纸白 240 → 213）、平均 2~5 级，
  看着就是「纸上一层湿气」，不是灰块；
- 播放 3 秒内的变化：山腰 22%、右山脊 48%、山脚 17%（看的是「整块有没有在挪」，
  这个数比单纯纹理流动时代高一个量级）；
- 不播放时 `animation-play-state: paused` 定格，三棵树 transform 是单位矩阵。

**验证时最容易骗自己的两件事**：① 隔几百毫秒截两帧比差异，量到的是树摇 + 落花，不是雾 ——
要先把动画全 `animation: none` 停住再比；② 采样点按"画稿 0.833 倍 + (-165,-48)"算，
实际画框偏移会随窗口变化，直接读 `getBoundingClientRect()` 才准。
③ 平均暗度会被雾缕以外的空白稀释，判断"脏不脏"要看**峰值**（>45 就该收），
判断"看不看得出"要看**3 秒变化率**（<15% 就该放）。

## 开屏（2026-12-01：同步 Flutter 的 2 秒开屏）

React 版把 Flutter 的开屏搬了过来：`src/components/SplashPage.tsx` 照抄
`flutter-app/lib/ui/splash_page.dart`（同一条 2 秒时间轴、同两套版式 —— 宽 <900 或
高 <480 走窄屏版，否则走海报版），`SplashGate.tsx` 负责播完 360ms 淡出到首页。

- **首页先挂载，开屏盖在上面淡出**；Flutter 那边是开屏结束后才建首页。Web 版的曲库、
  封面、音频都要挂载之后才开始读，延后 2 秒建树等于让首屏数据白等 —— 别照 Flutter 改回去。
- 开屏固定用暗色品牌色（`#0B0E0D` / `#F4F1E9` / `#2DE6A8`），不跟主题；系统开了
  「减少动态效果」时整层跳过（与 Flutter 的 `disableAnimations` 同义）。
- 版式数字全在 TSX 里算，CSS 只管定位与安全区：光点、声波振幅、文案块位置都挂在
  主视觉字号上，写成媒体查询在缩放时就会和 Flutter 对不上。
- 大字「听」的落位靠 canvas 字体度量反推**墨迹底边**（CSS 没有表意基线）。别把那套
  测量换成 `bottom: 0` 之类 —— 按文本框底对齐，声波线会横在字腰上。
- 时间轴是**逐帧累加**的，单帧步长夹 100ms（`MAX_FRAME_STEP_MS`）。别改回
  `now - 起点`：标签切后台、窗口被遮挡、主线程被首屏解析占住时 rAF 会停发或掉帧，
  按墙钟算的话回前台第一帧就直接 `t = 1`，表现就是「动画没播完就进了首页」。
- 线上「首屏 → 可用内容」因此多约 2.4 秒（2s 动画 + 0.36s 淡出），量启动耗时时先减掉它。

## 两个坑（都是踩过的）

**1. 必须用 `--dir`，不要用 `--file-path`。**
`--file-path` 只跟随页面里静态写死的引用（`<link>` / `<script src>` / `<img src>` / CSS `url()`），
而部分静态资源路径是 JS 运行时拼的（例如兜底封面 `assets/covers/cover-default.svg` 由 `src/lib/demo-data.js` 导出、由状态层拼给 `<img>`），内置字体样式表也是运行时挂进 `<head>`。
用 `--file-path` 发布实测漏过这类资源（线上 404，封面裂图、歌词字体不生效）；早先的 3 首 demo 音频正是这样漏掉的，那批示例曲目现已整体移除。
`--dir` 原样打包整个目录，才齐全 —— 已用 `+export` 拉回发布包核对过（120 项，封面字体都在）。

**2. 字体路径必须是相对当前页面的。**
`src/lib/lyric-fonts.ts` 里两个 `webFont` 从 `'/fonts/...'` 改成了 `'fonts/...'`：
dev 在根路径下解析结果不变；线上应用挂在 `/app/<id>/` 子路径，绝对路径会 404。
以后加内置字体样式表也照这个写法。

## 发布前本地自检（可选）

```powershell
Set-Location -LiteralPath publish
python -m http.server 5123 --bind 127.0.0.1
# 浏览器打开 http://localhost:5123/ ：封面、播放、歌词字体是否正常
```

## 线上歌词中转（汽水 / 酷狗）

线上静态站不能直连汽水、酷狗（两家都没有 CORS 头），`src/lib/lyrics-source.js`
在 production 构建里会自动把 `api/lyrics` 换成 CloudBase 中转；Flutter Web 也走同一个中转
（`flutter-app/lib/lyrics/relay_lyrics.dart`，仅 web 装配；安卓 / Windows 仍直连四源）。

```
https://caidan-1-d9glqugbu5be15778-1316655607.ap-shanghai.app.tcloudbase.com/api/lyrics
```

- CloudBase 环境：`caidan-1-d9glqugbu5be15778`，函数 `lyrics-relay-v2`，网关路由 `/api`；
- 网关路由必须 `enableSafeDomain=false`（关掉网关自己的跨域校验），由函数返回
  `Access-Control-Allow-Origin: *`；两边同时写会变成 `origin,*`，浏览器会判为非法多值；
- 中转里**只有汽水和酷狗**，两家并行（串行最坏 16s + 12s = 28s，超过客户端 25s 预算）；
  中文歌按 `酷狗 → 汽水` 裁决，西文歌按 `汽水 → 酷狗` 裁决；没词时返回
  `{status:'not-found', fallback:true}`，客户端继续自己的链路；
- 网易云**没进中转**（2026-11-26 决定）：它在浏览器里同样没有 CORS 头，补进来只多一家兜底、
  却要再维护一次部署。线上四源实际是：中文 `中转（酷狗 / 汽水）→ LRCLIB`，西文
  `LRCLIB → 中转（汽水 / 酷狗）`；网易云只在安卓 / Windows 上直连生效；
- 现网仍是旧版包（`汽水 → 酷狗` 串行）。仓库里的并行 + 按语言裁决版已经打好包：
  `cloudfunctions/lyrics-relay-v3.zip`（6185 B，`index.js` + `scf_bootstrap`）。
  CloudBase MCP 当前是 cloud mode，没有 `secretId/secretKey`，函数代码上传会被
  `InvalidAccessKeyId` / `assume role failed` 拒绝；更新时走 CloudBase 控制台，或先
  `tcb login` 再部署：
  ```powershell
  Set-Location -LiteralPath cloudfunctions
  node ..\node_modules\esbuild\bin\esbuild lyrics-relay/src/index.ts --bundle --platform=node `
    --format=cjs --target=node18 --minify `
    "--alias:opencc-js/t2cn=./lyrics-relay/opencc-shim.cjs" --outfile=lyrics-relay/index.js
  Copy-Item lyrics-relay/index.js lyrics-relay-package/index.js -Force
  python build_relay_zip.py lyrics-relay-v3.zip    # index.js + scf_bootstrap，权限位继承旧包
  ```
  然后在控制台把该 zip 作为代码包上传到函数 `lyrics-relay-v2`（重新部署）。上传前可以先在
  本地跑一遍核对：`cd lyrics-relay; node index.js`，再
  `curl "http://127.0.0.1:9000/api/lyrics?track_name=孤勇者&artist_name=陈奕迅&duration=256"`；
- 时长参数要准：汽水认歌卡「时长差 ≤20s」，`孤勇者` 传 272 会被判成别的版本而查不到，
  传 256 才有词。客户端传的是曲目真实时长，不用额外处理；
- 本地开发仍走 Vite 的 `api/lyrics`；需要临时改地址可设 `window.__LIGHT_MUSIC_LYRICS_PROXY__`。

## 线上中文译文（双语）

人工译文（网易云 `song/lyric?tv=1`）同样没有 CORS 头，浏览器直连必失败；CloudBase 上没有
`/api/translate`，所以 **Flutter Web 与 React 静态版都改用机翻兜底**：

- 客户端顺序不变：先按原有候选认歌链路走网易云；异常时（web 上必然异常）再逐行机翻；
- 机翻接口 `https://api.mymemory.translated.net/get`（CORS `*`），单包 ≤450 字符、按行换行发送，
  行数对不上就拆成逐行重试；结果按原歌词的时间轴回填（纯文本歌词按行号造等距时间戳）；
- `langpair` 按字符集判源语言（`ja|zh-CN`、`ko|zh-CN`、`ru|zh-CN`，其余 `en|zh-CN`）。
  **不要**改回 React 的 `Autodetect|zh-CN`：实测它会原样返回源文，等于没翻；
- 来源标注「机器翻译 · MyMemory」，界面上一眼能区分人工译文；
- Flutter 侧开关：`TranslateSource.machineFallback`，只在 `kIsWeb` 装配时开启
  （`flutter-app/lib/main.dart`），安卓 / Windows 不改行为。

## Flutter Web 版（独立应用）

- 线上地址：https://xcnmgeke1pja.doubao.link/app/app_17jrhp9mqyf
- 应用 ID：`app_17jrhp9mqyf`（应用名「流光音乐 Flutter」，类型 `modern_html`）
- 源码目录：`flutter-app/`，构建产物在 `flutter-app/build/web/`

### 重新发布

```powershell
# 1. 先按本地 base 构建（发布脚本会复制一份、把 base 改成应用子路径）
flutter build web --release --no-wasm-dry-run --no-web-resources-cdn --base-href "/" --pwa-strategy=none

# 2. 裁掉 skwasm/wimp/symbols，并生成线上快照 build/web-app
pwsh -File tool\prepare_web_deploy.ps1

# 3. 进快照目录，用相对路径发布
Set-Location -LiteralPath build\web-app
lark-cli apps +html-publish --app-id app_17jrhp9mqyf --path . --as user

# 4. 轮询到 finished 才算上线
lark-cli apps +release-get --app-id app_17jrhp9mqyf --release-id <上一步返回的 release_id> --as user
```

`build/web` 的 base 始终是 `/`，本地 8899 静态服务直接可用，不用再手改；`build/web-app` 是带应用子路径的线上快照，只用来发布，源码再改后它就过期。

### 发布包 20MB 限制：快照里的文楷换子集（2026-12-10）

发布平台把单应用打包体积限到 **20MB**，全量 `LyricWenKai.ttf`（25.3MB）一个人就顶爆配额（整包 26.8MB → 发布被拒 `packed tar.gz size ... exceeds 20971520 bytes limit`）。处理：

- `prepare_web_deploy.ps1` 第 3 步会把**发布快照里**的全量文楷换成子集
  （`assets/fonts/web/LyricWenKai.ttf`，3.5MB，由 `python tool\subset_lyric_wenkai.py`
  生成：ASCII / 常用标点 / 全角 / GB2312 6763 汉字 / 平假名片假名）。
  子集缺的罕用字走 `fontFamilyFallback`（Noto Serif SC → KaiTi → LightSans）。
- **安卓 / Windows / 本地 `build/web` 不受影响**，仍是全量字体；仓库里两份并存
  （`assets/fonts/LyricWenKai.ttf` 全量 + `assets/fonts/web/` 子集）。
- 子集没生成时脚本只 Warning 不阻断 —— 那样发布会超限被拒，记得先跑 python 脚本。

### 首屏加载（2026-11-25 治过一次「白屏十秒」）

问题现象：线上点开先白屏约 10s，之后才看到开屏页。原因是首帧前要下的东西太多：

- CanvasKit 默认从 `https://www.gstatic.com/flutter-canvaskit/<engineRevision>/` 拉，国内经常几分钟都下不来（Chrome 走 `chromium/canvaskit.wasm`，5.2MB）；
- 两款随包歌词字体当时写在 `pubspec.yaml` 的 `fonts:` 里，会被列进 `assets/FontManifest.json`，而 Flutter Web **会在首帧前把清单里的字体全部下载完** —— 光是霞鹜文楷就 24.7MB；
- 主包 `main.dart.js` 3.5MB。

现在三条都治了：

1. 构建加 `--no-web-resources-cdn`，`flutter_bootstrap.js` 里会写 `"useLocalCanvasKit":true`，canvaskit 从应用自己的 `canvaskit/chromium/` 取；
2. 两款歌词字体改成普通 `assets:`（不再进 FontManifest），由 `lib/theme/lyric_fonts.dart` 的 `ensureLyricFontLoaded()` 在**选中或恢复预置**时才用 `FontLoader` 注册 —— 不选就用不到，首屏零成本；
3. `web/index.html` 里放了一层纯 HTML 的**加载占位**（品牌小标 + 名字 + 一条走动的细线，只用 transform 动画，跑在合成线程上），收到 `flutter-first-frame` 就淡出（约 250ms），把画面交给 Flutter 的 2 秒开屏（`lib/ui/splash_gate.dart`，Web 与移动 / 桌面一致）。这样首帧前有反馈、不白屏；**开屏动画只播一次，而且由引擎渲染** —— 首屏还在解 JS / wasm 时主线程再忙也不会掉帧。别再让 HTML 层去复刻开屏动画：CSS 动画在主线程繁忙时会「先出字、几秒后才出细线、然后被切掉」，2026-11-25 晚就是因为这个被否掉过一次。

还有一层藏在引擎里：Flutter Web 的中文字形兜底会去 `fonts.gstatic.com` 拉 Noto Sans SC 分片，国内网络连不上就一直等。解法是随包一份 **Noto Sans SC 的 GB2312 子集**（`assets/fonts/LightSansSC.otf`，1.58MB，由 fontTools 从 `NotoSansSC-Regular.otf` 裁出 7933 个字形，覆盖 ASCII / 拉丁 / 常用标点 / 全角 / GB2312 6763 汉字），在 pubspec 里注册成 `LightSans`，`lib/theme/app_theme.dart` 把它挂到 **Web 主题的 `fontFamilyFallback`** 上：拉丁仍走 Roboto（排版不变），常用中文就地渲染；`lib/theme/lyric_fonts.dart` 与 `lib/cover/generated_cover.dart` 的字体链也补了这个家族。移动端有系统字体，不挂。

实测（本机静态服务、回环地址）：首帧 `data-first-frame-ms` ≈ 1.2s；启动网络只有 `flutter_bootstrap.js`、`canvaskit/chromium/*`、`main.dart.js`、`FontManifest.json`、`LightSansSC.otf`（1.6MB）、图标字体、本地 Roboto，**`fonts.gstatic.com` 请求数为 0**，**没有任何歌词字体**。构建目录 50.3MB（含各渲染器与两份歌词字体），发布 zip 24MB。

2026-11-25 补的一档：Web 上又**主动**往 FontManifest 里放了一份 `LightSans`（Noto Sans SC 的 GB2312 子集，1.58MB），用来替掉引擎运行时从 `fonts.gstatic.com` 现拉的中文兜底 —— 那份兜底没下完时中文先画方块，歌词一进播放器就「乱码几百毫秒再恢复」。这份字体的取舍：首帧前多下 1.58MB（有浏览器缓存、启动屏盖着），换来中文（含歌词、歌名、封面字）从第一帧起就地渲染。**再大就别这么干了**，照第 3 条走按需注册。

2026-11-26 补的韩文一档（`LightSansKR`，Noto Sans KR 的**谚文子集**）：线上反馈韩语歌词「一行里有的字正常、有的方块」（`가▢ 아파하는 너를...`）。原因是 GB2312 子集里一个谚文都没有，韩文只能落到引擎兜底 —— 它按 unicode-range 从 `fonts.gstatic.com` 拉 Noto Sans KR 分片，国内网络拉不全，就出现「同一行两种结果」。现在随包 `assets/fonts/LightSansKR.ttf`（2.26MB，fontTools 从 Noto Sans KR Regular 裁出：U+AC00–D7A3 全部 11172 个音节 + 谚文字母 + ASCII / 常用标点 / 全角，丢掉 GSUB/GPOS；SIL OFL，LICENSE 同目录），家族名 `LightSansKR`，挂在 `LightSans` 之后（中文子集没有谚文，引擎逐字降级时自然分流）。

- **不进 `fonts:`**：2.26MB 塞进 FontManifest 就是首帧前必下完，多数用户看的是中文歌，不值。按普通 `assets:` 打包，由 `lib/theme/fallback_fonts.dart` 的 `ensureKoreanFallbackLoaded()` 在 `main()` 里 unawaited 注册（与 prefs / 曲库还原并行，不挡首帧），注册成功后 `kFallbackFontEpoch` 加一、`app.dart` 监听它整树重建一次，把已经排过版的段落重新排一遍。
- 只在 Web 注册（`platformIsWeb` 守卫）：桌面 / 移动有系统韩文字体，不多背这份常驻内存。字体本身进了 APK（`assets:` 是无条件的），2.26MB / 91MB 无所谓，安卓侧没引用它。
- 失效兜底：`FontLoader` 失败只记一条 `debugPrint`，歌词照常沿 fallback 链降级（韩文可能仍是方块），下次调用重试；不抛、不阻断渲染。

### 开屏（2026-11-25 晚：改成「加载占位 → Flutter 开屏」）

HTML 层不再复刻开屏，只做加载占位：居中 40px 品牌标 + 15px「流光音乐」+ 一条 `transform` 动画的细线，`flutter-first-frame` 一到立即淡出 250ms。开屏动画交回 `lib/ui/splash_gate.dart` / `splash_page.dart`，Web 与移动端一样播 2 秒 —— 引擎渲染，不会因为首屏解包占着主线程而掉帧。

版式同时对齐首页头部（此前是 12.5px 品牌字配 152px「听」，用户嫌上小下大）：

- logo 40（原 38）、品牌名 15 / w600 / 字距 0.6（原 12.5 / w500 / 1.4）、右上英文 10 / 字距 1.7（原 7.5 / 1.9）；
- `scale = (width / 334).clamp(0.86, 1.0)`，上限从 1.16 收到 1.0，桌面端「听」不再顶到 176px；
- 时序不变（2s 归一化：品牌 0→0.26、大字 0.08→0.44、细线 0.32→0.55、光点 0.50→0.64、底部短线 0.46→0.64、文案 0.54→0.74），播完在终态停 0.5s 再切首页，不会「一闪而过」。

实测：本机首帧 ~1.0s、到首页 ~3.4s；线上冷启动首帧 ~4.9s（`canvaskit.wasm` 2.6s、`main.dart.js` 2.3s 并发下载），加开屏约 7.3s。首帧期间加载占位一直盖着，不会再出现白屏或空白。

### 大屏开屏（2026-11-26：1920 上一片黑，改海报版式）

现象：1920×981 打开，整屏只有一枚 152px 的「听」挤在左中，右侧与上下全是黑，用户反馈「太空」。

现在 `lib/ui/splash_page.dart` 分两套版式，断点沿用 `Breaks.desktop = 900`（另加高度 ≥480，避免横条窗口被硬套）：

- **窄屏（<900）**：原移动端版一动不动 —— 品牌行 / 大字 / 竖线光点 / 底部文案；页边距仍是 `SafeArea(minimum: 28,22,28,26)`，别改成「SafeArea + Padding」叠加，刘海机上会变成双倍边距。
- **大屏（≥900）**：海报构图。页边距按档位给（≥1680 用 64/40/52，否则 48/32/40）；logo 56/52；品牌字 `logoSize*0.34`；「听」取 `min(内容高 58%, 内容宽 36%, 720)`（上限别再收紧到 520 左右，2560×1440 上会缩得比 1080p 还小），底边压在 y=72% 的声波线上；右侧一根从品牌行垂到光点的竖线，文案块（LISTEN + 把此刻，交给声音）贴竖线放在右半幅中段；左下角一行 `LIGHT MUSIC PLAYER`。一条 `_SoundFlowPainter` 的正弦声波从大字右缘横贯到右页边，线上有一段薄荷绿高光沿线跑过，末端是呼吸的光点 —— 原来那根竖线搬到大屏解决不了横向空白，这里换成横线。
- **正中间那圈唱片纹**：`_GroovePainter` 画 9 圈同心圆（半径 `min(内容高 27%, 232)`，圆心 `(内容宽 57%, 内容高 43%)`），越外圈越淡，外圈带一小段会轻微摆动的薄荷绿弧、圆心一颗小点。圆心定在 43% 是为了让外圈正好和声波线相切 —— 落在 45% 时最外一圈会被声波线切一刀。1920 上只有这一块「面」能压住中部的黑，删掉就又回到「一个大字 + 一片空」。
- **大字必须按表意基线落位**：`computeDistanceToActualBaseline(TextBaseline.ideographic)` + 0.06em 的下伸补偿。按西文基线或文本框底对齐，Noto 的中文字形会整体低 0.2em 左右，声波线会横在字腰上（本版第一稿就是这个毛病）。
- **底光要铺满整屏**：那层 5% 薄荷绿径向渐变放在全屏 Stack 里，别塞进带页边距的 Stack —— 否则会在页边处露出一个色块矩形边界。
- 时序仍按 2s 归一化：品牌 0–0.26、大字 0.08–0.44、竖线 0.40–0.68、声波绘制 0.30–0.64、高光 0.52–1.0、光点 0.66–0.82、文案 0.50–0.72；手机版时序完全未改。

版式核对用 `flutter test` 临时 golden（1920×981 / 1440×900 / 1366×768 / 390×844，`FontLoader('LightSans')` 载入随包字体），核对完即删，不留在仓库。

### 首屏交接（2026-11-26：治手机浏览器「黑屏几秒 + 占位屏一闪而过」）

现象：手机浏览器打开线上地址，先全黑几秒，然后加载占位屏（品牌小标 + 走动细线）出现，不到一秒就被切走，直接进开屏。

原因两条，都是 2026-11-25 那版的实现细节：

1. **引擎脚本跟着文档解析就开跑**。手机上大文件一旦命中缓存（托管只给 `last-modified`，浏览器走启发式缓存），`main.dart.js` 的解析 / 编译会在**第一次绘制之前**把主线程占满 3~5s，首屏绘制被推到编译之后 —— 于是「先黑」。桌面端网络慢（2~3s 才下完），编译反倒排在绘制之后，所以本地和桌面复现不出来。
2. **占位屏撤得太早、太干脆**。`flutter-first-frame` 一到就 250ms 淡出，而 Flutter 开屏的头 0.5s 几乎是一屏空的（品牌行 0→0.52s 才淡入），交接那一刻看起来就是「闪一下」。

现在的做法（`web/index.html`，常数在脚本顶部）：

- **先上屏，再拉引擎**：占位屏在两个 `rAF` 之后才注入 `flutter_bootstrap.js`，保证第一次绘制已经提交；另挂一条 1s 纯计时兜底，防后台标签页 rAF 被节流导致引擎不启动（用户从别的 App「新标签打开」时常见）。
- **交接留出余量**：首帧到达后再盖 `HOLD_AFTER_FRAME=320ms`，且占位屏至少完整露脸 `MIN_VISIBLE=720ms`，然后用 `FADE=460ms` 淡出 —— 淡出的这段正好盖住开屏「几乎全黑的第一段」，落点是品牌行已就位、大字正在升起的画面。
- **删掉「看到 flutter-view 就撤」的 120ms 轮询兜底**：它会在首帧之前就把占位屏撤掉，留下一段真黑屏（弱机器上实测提前 3s）。改成 16s 兜底，事件缺失才交画面。

实测（本机静态服务 + 手机尺寸 390×844 + 4G 节流 1.5MB/s）：首绘 0.4~0.6s，首帧 8.7s，占位屏一直盖到首帧后 ~0.8s 才淡出，淡出期间开屏已成型；`local + 6x CPU` 模拟弱机时旧版会在首帧前 3s 撤屏（黑屏 3s），新版不会。**别再把 `flutter_bootstrap.js` 写回 `<script src>` 静态标签，也别把占位屏的撤出改回「首帧即撤」。**

### 刷新为什么还要重下（2026-11-25 排查）

线上连续刷新两次实测：`main.dart.js` 各 2.1~3.5s、`canvaskit.wasm` 各 2.6~3.1s，说明**每次都走网络**。原因不在包，在托管：

- 平台把每个资源 302 到 `lf-miaoda-compiled-static.feishucdn.com/app_17jrhp9mqyf/<版本>/...?t=...&X-Tos-Expires=600` 的签名地址；
- 最终响应只有 `last-modified`，没有 `Cache-Control` / `ETag`，也没有 `gzip` / `br`（`main.dart.js` 实测 `content-length: 3,662,475`，明文）；
- 所以每次刷新都要重拉 `main.dart.js` 3.66MB + `canvaskit.wasm` 5.18MB + `LightSansSC.otf` 1.58MB ≈ **10.4MB**，首帧 5~7s。

试过自建 Service Worker 缓存：本地 `localhost` 有效（第二次首帧 1.3s，两个大文件命中缓存后 36~54ms），但**线上注册直接被拒**：

```
SecurityError: The script resource is behind a redirect, which is disallowed.
```

`sw.js` 同样会被 302 到 CDN，而 Service Worker 脚本不允许重定向 —— 这条路在现有托管上走不通，已撤掉（`web/sw.js` 不再存在，发布脚本也不再注入构建号）。

真要压到「刷新几乎零下载」，只有两条路：

1. **平台侧**给静态资源加长缓存 + 压缩（`Cache-Control: public, max-age=31536000, immutable` + gzip/br），并且别每次 302 到新的签名地址；
2. **换静态托管**（例如 CloudBase / 自建 CDN），自己配 headers：gzip 后 10.4MB → 约 3.5MB，二次访问接近 0。

只做包体瘦身（`deferred components` 拆非首屏模块、字体子集从 GB2312 缩到常用 3500 字）大约能省 1~2MB、首帧快 1s 左右，但换不来「刷新不下载」。

### 雾（2026-12-07：Flutter 端对齐 React）

React 那边六轮迭代出来的雾（淡墨 0.31、絮状纹理、整团不规则游走 + 内层纹理横移），
Flutter 侧在 `flutter-app/lib/ui/sangmo_backdrop.dart` 的 `_AirPainter` 里按同一套参数重做，
纹理直接用 React 的两张 webp（`flutter-app/assets/sangmo/mist-veil.webp` / `mist-wisp.webp`，
由 `tools/sangmo-scene/make-mist-texture.py` 生成，别在 Flutter 里另做一份）。

三处**只能在 Skia 里验证、CSS 上不成立**的坑：

1. **`BlendMode.dstIn` 只处理「画到了」的像素。** 只想用椭圆遮罩收软边，就画了一个圆 ——
   圆外的矩形像素根本没被清空，屏幕上是一块见方的灰砖，四边直角清清楚楚。
   遮罩必须**铺满整个 rect**（`drawRect` 一个比 rect 略大的矩形，渐变自己负责椭圆），
   圆/矩形取舍不是审美问题，是 alpha 混合的语义问题。
2. **`ui.Gradient.radial` 的 `matrix4` 是「shader 空间 → 画布」的正向变换**，不是平时习惯的逆变换。
   传 `translate(center)+scale(rx,ry)` 会让遮罩在矩形里几乎恒定（四边残留一圈极淡的直角框）。
   要做椭圆就用**画布变换** `canvas.translate/scale` + `drawCircle`，别碰那个 matrix 参数。
3. **纹理纵向不能跟着 `sy = sx` 等比。** 窄屏那一缕是 86×110（竖长），等比缩放会把 307 高的纹理
   压成中间 26px 一条，上下全是 `TileMode.clamp` 拉伸出来的平色 —— 又是一块方砖。
   纵向按 `rect.height * 1.15 / 纹理高` 铺、居中，多出来的 15% 用来把首尾接缝推到 rect 外面。

另外两条与 React 对齐的细节：窄屏（`size.width < 900`）只画第一缕、矩形按屏幕比例
（28% / 46% / 22%×13%），对应 CSS 那条媒体查询；雾的浓度靠 `srcIn` 染色时乘 `tone.a × k`
（**不要用 `ColorFilter`**，见下），峰值落在 27 级、纸底 243 左右。

### 树与水（同一天一起对齐的）

树丛（`tree-grove`）在 React 是**两层斜切叠加**，Flutter 侧照抄：

| | 幅度 | 周期 | 起点 |
| --- | --- | --- | --- |
| 外层 `--grove` | `skewX ±1.9°` | 11s | 25% 帧 = 0° |
| 内层 `.sangmo-trees__leaf` | `skewX ±0.45°` | 4.3s | 25% 帧 = 0° |
| 山脚 `hill` | `rotate ±2.2°` | 8s | 25% 帧 = 0° |

一层正弦是等幅钟摆，两段不同周期叠起来才像风。两层的 `transform-origin` 是**同一个点**
（画稿 672,1088，相对树丛左上角 = `pivot - rect.topLeft`），斜切角可以直接相加。

> CSS 那边靠 `animation-delay: -2.75s / -1.075s`（各周期的 25%）让首帧落在 0°；
> Flutter 的时钟从 0 起、`sin(0) = 0`，天然对齐，不用负相位。
> **例外是播放中暂停**：两边都会冻在当前那个角度，不会回 0 —— 这是有意的，
> 暂停是定格不是回卷。

水（`_glints`，12 道）补了一条以前漏掉的：`sangmo-glint` 的 0% 是 `scaleX(0.55)`、
100% 是 `scaleX(1.15)`，绕中心缩放。只做位移不做缩放的话，波光是一条固定宽度的白杠
在平移，不像水在闪。

> 上面这整套（树的摆动 + 雾的游走 + 水的波光）**当天晚上就全部撤掉了**，见下一节。
> 参数留在这里只作对照，不要再按它改回去。


### 收口：只剩落花（2026-12-07 晚，两端一起）

用户原话：「中国风里面加的动画效果还是不好，还原到只有叶子飘落的动画，其他的动画效果
都不要了」。于是这一轮不是调参，是**删功能**：

React 端
- `.sangmo-air` 整层从 `SangmoScene.tsx` 里删掉（`MISTS` / `LAKE` / `SHORE` 三张表、
  `pct()` 换算一并删除），CSS 第 20.3 节整段删除（雾的遮罩 / 两层絮 / 七节点游走 /
  纵向 lift / 波光 keyframes / 窄屏媒体查询 / 夜间两条）；
- 树的 `animation: sangmo-sway-hill / -grove / -grove-leaf` 与三条 keyframes 删除，
  `transform-origin`、`will-change` 一并去掉 —— 树现在只是**一张贴回原位的图**；
- `--scene-play` 总闸缩到只服务 `.sangmo-glow`；`--sangmo-mist-tone` / `--sangmo-glint` /
  `--sangmo-glint-ink` 三个变量删除；`src/assets/sangmo/mist-*.webp` 两张纹理删除。

Flutter 端
- 删 `_AirPainter`（雾的 `srcIn` 染色 + `dstIn` 软边 + 纹理平铺）、`_Mist` / `_mists`、
  `_wanderAt/X/Y/S`、`_liftAt/Y`、`_Glint` / `_glints`、`_mistToneLight/Dark`、
  `_glintLight/Ink`、`_loadMistTextures` / `_decode` 与 `_veilImage/_wispImage`；
- `_TreeLayer` 去时钟、`_TreeLeaf` 换成 `_TreeImage`（只留 `Image.asset` + 磨砂），
  `_Tree` 只剩 `asset/rect/label` 三个字段；
- `pubspec.yaml` 去掉两张雾纹理的注册，`assets/sangmo/` 下的文件删除。

**树那一层不能跟着删**：底图 `mountain-day-plate.jpg` 里树的位置是补平的，删掉图层
左下角就是个空洞。所以「静止」是目前唯一正确的状态 —— 树在，只是不动。

测试也跟着反过来：`test/ui/sangmo_backdrop_test.dart` 原来断言「t=2 时树必须位移 >
0.5px」，现在断言「位移 < 0.01px」（标题改成「且不再摆动」）。再有人把树摇回来，
这条会立刻红。

冒烟结果（线上 release `7716593211909295115` / `7716593551929658625`）：
React 页面 `sangmo-air` = 0 个、`sangmo-trees__tree` = 2 个、花瓣 14 片，
console 无错误、无 4xx；Flutter Web 首屏正常。


### 发布这版时踩到的：`+html-publish` 有 20MB 上限

Flutter 包 53.7MB（霞鹜文楷 24.7MB 在 `assets/assets/fonts/` 里按需加载，压缩几乎无效），
`+html-publish --path .` 打包成 tar.gz 25.9MB，直接被服务端拒：

```
packed tar.gz size 25997811 bytes exceeds 20971520 bytes limit
```

所以 **Flutter Web 版走 `+deploy --dir .`**（整目录上传、不做引用跟随，包多大都能发），
`+html-publish` 留给 React 那种几十 MB 以下的静态站。两条命令都是 `--as user`。



### 四个坑（都是踩过的）

**1. `--base-href` 必须 `/` 开头、`/` 结尾。**
写 `./` 会被直接拒掉（`--base-href should start and end with /`）。所以 Flutter 版不能像 React 那样用相对 base，只能把应用子路径写死；应用 ID 变了就得重新构建。

**2. 加 `--pwa-strategy=none`，别让 service worker 缓存住旧包。**
Flutter Web 默认生成 `flutter_service_worker.js`，线上更新后用户仍会被旧缓存命中，看到上一版界面。

**3. 大字体不要写回 `pubspec.yaml` 的 `fonts:`。**
写进 `fonts:` = 进 FontManifest = 首帧前必然下载完。得意黑 2.5MB 还能忍，霞鹜文楷 24.7MB 就是十几秒白屏。两个歌词字体现在是 `assets:`，靠 `ensureLyricFontLoaded()` 按需注册；新增大字体也照这个路子。

**4. `+deploy` 报的「missing reference」是误报。**
现在报三条：
```
/fonts/MaterialIcons-Regular.otf
/assets/fonts/LightSansSC.otf
/fonts/fallback/Roboto-Regular.ttf
```
发布工具按站点根去查，但 Flutter 实际放在 `build/web/assets/`（FontManifest 里的 asset 字段是相对 `assets/` 的，于是字体落在 `build/web/assets/assets/fonts/`），运行时按 `<base>` 拼路径取。核对：`Get-ChildItem build\web\assets -Recurse -File -Filter *.otf`，图标字体 9.8KB、LightSans 1.58MB、Roboto 168KB，都在包里；线上 GET `<base>/assets/assets/fonts/LightSansSC.otf` 是 200（HEAD 不支持，会回 404，别拿 HEAD 判）。

### 其他注意

- `--dir` 只认相对当前目录的路径，绝对路径会被拒。
- `build/web/` 里别留临时文件（测试音频、截图、zip），`--dir` 会原样打进包。
- `buildConfig` 只声明了 canvaskit 渲染器，发布前可以删掉用不上的 `canvaskit/skwasm*.{js,wasm}`、`wimp*.{js,wasm}` 和 `*.symbols`，包体从 68.8MB 降到 48.6MB，不影响运行。
- 判断成败同样看返回 JSON 的 `ok`，发布后别拿浏览器访问 `online_url` 判断可用性（可能没登录态）。
- Flutter Web 的音频字节落 `light_music_audio` 这个 IndexedDB 库（按曲目懒读，不预热），刷新后点一下就能继续播；频谱 `.bin` 缓存在 `light_music_assets`，刷新后仍是真频谱。**旧版本网页导入的曲目没有音频落库**，升级后需要重新选一次同一个文件（id 由引用派生，不会新增重复曲目），之后刷新都能播。
- 常见中文已随包：`assets/fonts/LightSansSC.otf`（Noto Sans SC 的 GB2312 子集，1.58MB，FontManifest 里叫 `LightSans`），由主题的 `fontFamilyFallback` 与 `applyLyricFont()` 兜底链引用。只有 GB2312 之外的字（生僻字、Emoji 等）才仍会去 `fonts.gstatic.com` 拉引擎的 Noto 分片，那些字会先画一下方块。往后不要再往 `fonts:` 里塞大字体（首帧前必下完，见下一条）。


## 注意

- 发布是异步的，`+release-get` 看到 `status=finished` 并且有 `online_url` 才算上线。
- 判断成败看返回 JSON 的 `ok`，不要看退出码。
- 发布后不要再拿 curl / 浏览器去访问 `online_url` 判断可用性：检查环境可能没有登录态，打开的是登录页。
- `publish/` 里别留 zip / 临时文件：`--dir` 会把目录里所有东西都打进包。
