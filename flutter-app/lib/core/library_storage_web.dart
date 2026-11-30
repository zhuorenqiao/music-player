// lib/core/library_storage_web.dart
//
// 曲库存档的 Web 实现：浏览器没有可写的应用目录，落到 localStorage 的键上。
//
// 容量：localStorage 一般给 5MB / 源。曲库存的是元数据（每首约 200 字节），
// 几千首也在 1MB 以内；音频字节从不进这里。配额被顶满时 [writeText] 抛出，
// 由 `LibraryRepository._write` 的 catch 吞掉（与磁盘写失败同一路处理）。
import 'package:web/web.dart' as web;

import 'library_storage_api.dart';

LibraryStorage createLibraryStorage(String directory) =>
    _LocalStorageLibraryStorage('light-music-library:$directory.');

class _LocalStorageLibraryStorage implements LibraryStorage {
  _LocalStorageLibraryStorage(this.prefix);

  final String prefix;

  String _keyOf(String name) => '$prefix$name';

  @override
  Future<String?> readText(String name) async {
    try {
      return web.window.localStorage.getItem(_keyOf(name));
    } catch (_) {
      // 隐私模式 / 存储被禁用：当作没有存档，交给上层按「首次启动」处理。
      return null;
    }
  }

  @override
  Future<bool> exists(String name) async {
    try {
      return web.window.localStorage.getItem(_keyOf(name)) != null;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> writeText(String name, String text) async {
    web.window.localStorage.setItem(_keyOf(name), text);
  }

  @override
  Future<void> copy(String from, String to) async {
    final value = web.window.localStorage.getItem(_keyOf(from));
    if (value == null) return;
    web.window.localStorage.setItem(_keyOf(to), value);
  }

  @override
  Future<void> delete(String name) async {
    try {
      web.window.localStorage.removeItem(_keyOf(name));
    } catch (_) {
      // 同上：删不掉不影响正确性。
    }
  }
}
