// lib/core/library_storage_io.dart
//
// 曲库存档的桌面实现：就是 `<directory>/<name>` 上的真实文件。
//
// 写入用 flush，保证「写完立刻被杀进程」也能留下完整内容；目录在写入时递归
// 创建（archive 第一次保存时目录可能还不存在）。
import 'dart:io';

import 'library_storage_api.dart';

LibraryStorage createLibraryStorage(String directory) =>
    _FileLibraryStorage(directory);

class _FileLibraryStorage implements LibraryStorage {
  _FileLibraryStorage(this.directory);

  final String directory;

  String _pathOf(String name) => '$directory${Platform.pathSeparator}$name';

  @override
  Future<String?> readText(String name) async {
    try {
      final file = File(_pathOf(name));
      if (!await file.exists()) return null;
      return await file.readAsString();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> exists(String name) async {
    try {
      return await File(_pathOf(name)).exists();
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> writeText(String name, String text) async {
    final file = File(_pathOf(name));
    await file.parent.create(recursive: true);
    await file.writeAsString(text, flush: true);
  }

  @override
  Future<void> copy(String from, String to) async {
    await File(_pathOf(from)).copy(_pathOf(to));
  }

  @override
  Future<void> delete(String name) async {
    try {
      final file = File(_pathOf(name));
      if (await file.exists()) await file.delete();
    } catch (_) {
      // 删不掉（被占用 / 权限）：下一次写入会覆盖它，不影响正确性。
    }
  }
}
