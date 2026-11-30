// lib/core/platform_files.dart
//
// 平台文件层的唯一入口：按平台条件导出桌面实现或 Web 实现。
// 上层（封面落盘、曲库存档、歌词缓存、导入、UI 显示）只 import 这个文件，
// **不要**直接 import `platform_files_io.dart` / `platform_files_web.dart`，
// 否则 Web 构建会立刻把 `dart:io` 拖进编译图。
//
// 判断条件用 `dart.library.js_interop`：Web（dart2js / dartdevc）为真，
// 桌面 / 移动（dart:io）为假。两份实现的导出符号必须完全一致。
export 'platform_files_io.dart'
    if (dart.library.js_interop) 'platform_files_web.dart';
