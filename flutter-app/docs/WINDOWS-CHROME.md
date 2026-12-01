# Windows 窗口外壳（无边框 + 自绘标题栏）

2026-11-30 起，Windows 端不再使用系统的标题栏：最小化 / 最大化 / 关闭三颗按钮
画在应用自己的标题栏里（酷狗桌面端那种做法），窗口本体去掉 `WS_CAPTION`。

## 一句话结构

```
windows/runner/win32_window.cpp   无边框窗口样式 + WM_NCCALCSIZE + 最大化按工作区
windows/runner/flutter_window.cpp light_music/window_chrome 通道（最小化 / 最大化 /
                                  关闭 / 拖动 / 八向缩放 / 最大化状态回推）
lib/core/window_chrome.dart       上面那条通道的 Dart 包装（非 Windows 全是空操作）
lib/ui/window_title_bar.dart      WindowFrame + 46px 标题栏（品牌 / 三颗按钮 /
                                  拖动热区 / 八条缩放热区）
lib/app.dart                      MaterialApp.builder 里套 WindowFrame（在路由之上）
```

## 为什么是这套做法

- **去掉 `WS_CAPTION`，保留 `WS_THICKFRAME`**：前者让系统那圈非客户区（含标题栏）
  整块消失；后者保住 DWM 投影、贴边分屏（Aero Snap）和 `WM_NCLBUTTONDOWN` 触发的
  模态拖动 / 缩放循环。`WS_MINIMIZEBOX / WS_MAXIMIZEBOX / WS_SYSMENU` 一起保留，
  任务栏右键菜单和 Win+↑/↓ 照常可用。
- **`WM_NCCALCSIZE` 直接返回 0**：整块窗口都是客户区，Flutter 才能把标题栏画到
  窗口最上沿。副作用是系统那圈 8px 的「看不见的缩放边」也没了，所以缩放交给
  Dart 侧铺在窗口四周的八条热区（`WindowFrame._resizeHandles`），按下就发
  `startResizing`，不等手势 slop。
- **`WM_GETMINMAXINFO` 把最大化钉在显示器工作区**：无边框 + `WS_THICKFRAME` 的
  窗口默认会最大化到整块屏幕、压住任务栏。`ptMaxPosition` 要减掉 `rcMonitor`
  原点，否则副屏上会偏。
- **不用 `SendMessage` 发 `WM_NCLBUTTONDOWN`**：它会进系统的模态循环，把平台线程
  钉在那儿直到松手；用 `PostMessage`，拖窗口时通道还能跑别的消息。
- **标题栏底色是「整窗渐变」的顶上 46px**（`_BackdropSlice` 用一个整窗大小的盒子
  上对齐、外面裁掉），不是另画一条渐变 —— 46px 高的盒子会把渐变轴挤成近水平，
  右端直接跑到终点色，接缝处与页面顶部差一截。
- **放在 `MaterialApp.builder`**：在 `Navigator` 之上，音乐页 / 电台页 / 休眠页 /
  歌词页 / 提示条全在同一个标题栏下面，换页时标题栏不重建。

## 维护注意

- **`windows/runner/*.cpp`、`*.h` 必须保持纯 ASCII**。MSVC 用 `/W4 /WX` 且没有
  `/utf-8`，源码里有中文（UTF-8 无 BOM）会报 C4819，而它被当成错误 —— 一次就是
  几十分钟的构建。注释一律写英文，中文说明放在这份文档和 Dart 侧。
- 标题栏高度 `kWindowTitleBarHeight = 46`；`WindowFrame` 同时把子树的
  `MediaQuery.size` 减掉这 46px，按视口高度算尺寸的界面（stage / 抽屉 /
  波形选择器）才不会多算一条标题栏。
- 最大化状态由原生在 `WM_SIZE` 后推回 Dart（`maximizedChanged`），标题栏据此切
  「最大化 / 还原」图标并收起缩放热区。

## 已知未做

- **Win11 的「悬停最大化按钮出贴靠布局」**：需要 `WM_NCHITTEST` 对按钮矩形返回
  `HTMAXBUTTON`，原生侧还不知道 Dart 画在哪儿；目前按钮只有最大化 / 还原。
- **标题栏右键系统菜单**：无边框之后系统菜单没有入口，需要的话可以加一条
  `TrackPopupMenu(GetSystemMenu(...))` 的通道方法。
- **窗口尺寸 / 位置不持久化**：与改动前一样，每次启动 1280×720。
- 只影响 Windows：`WindowChrome.isSupported` 在 Web / 安卓 / iOS / macOS / Linux
  上恒为 false，`WindowFrame` 原样返回 child，版式一个像素都不动。
