// lib/library/audio_filter_scan.dart
//
// 目录扫描的平台入口：桌面真正枚举文件系统，Web 恒为空（浏览器没有目录树）。
export 'audio_filter_scan_io.dart'
    if (dart.library.js_interop) 'audio_filter_scan_web.dart';
