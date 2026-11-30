// lib/core/app_paths.dart
//
// 数据目录解析的平台入口：桌面走 `path_provider`，Web 走固定虚拟前缀。
export 'app_paths_io.dart' if (dart.library.js_interop) 'app_paths_web.dart';
