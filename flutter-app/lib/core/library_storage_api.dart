// lib/core/library_storage_api.dart
//
// 曲库存档的存储介质抽象：只关心「按文件名读 / 写 / 判存在 / 复制 / 删除一段
// 文本」，不关心它是磁盘上的文件还是 localStorage 里的一个键。
//
// 由 `library_storage.dart` 条件导出具体工厂；桌面上是真实文件（保留 tmp/bak
// 轮转所需的 copy/delete），Web 上是 localStorage 键。
abstract interface class LibraryStorage {
  Future<String?> readText(String name);

  Future<bool> exists(String name);

  Future<void> writeText(String name, String text);

  /// 同目录内的复制（`.tmp` → 正式文件那一步的退路）。
  Future<void> copy(String from, String to);

  Future<void> delete(String name);
}
