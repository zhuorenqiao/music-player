// lib/core/library_storage.dart
//
// 曲库存档介质的平台入口：桌面是目录里的真实文件，Web 是 localStorage。
export 'library_storage_io.dart'
    if (dart.library.js_interop) 'library_storage_web.dart';
