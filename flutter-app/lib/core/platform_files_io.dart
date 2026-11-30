// lib/core/platform_files_io.dart
//
// 平台文件层的桌面 / 移动实现：**一切资源就是文件系统里的一个真实路径**。
// 这一份必须与 `platform_files_web.dart` 导出**完全同一组函数名与签名**
// （`platform_files.dart` 按 `dart.library.js_interop` 条件导出），任何一边
// 单方面改名都会在 Web 构建时才暴露，所以改签名请两边一起改。
//
// 这一层的职责只有一个：把「一个字节资源」（封面、歌词缓存、临时音频）表达成
// 一个字符串引用，并让上层用同一套 API 读、写、判存在、拿去播放。桌面端不需要
// 任何虚拟化，引用就是绝对路径。
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/painting.dart' show FileImage, ImageProvider;

/// 当前平台是不是浏览器。导入器据此决定建「真实路径句柄」还是「内存资源句柄」。
const bool platformIsWeb = false;

/// 目录 + 文件名 → 资源引用（桌面用平台分隔符，与既有落盘路径逐字一致）。
String platformJoin(String directory, String name) =>
    '$directory${Platform.pathSeparator}$name';

/// 写一个资源文件，返回绝对路径；任何失败返回 null（调用方一律按「没写成」处理）。
Future<String?> platformWriteBytes(
  String directory,
  String name,
  Uint8List bytes,
) async {
  try {
    final file = File(platformJoin(directory, name));
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes, flush: true);
    return file.absolute.path;
  } catch (_) {
    return null;
  }
}

/// 按完整引用写一个资源（桌面保留「先写 .tmp 再 rename」的原子语义：
/// 外部不会读到半截缓存）。
Future<String?> platformWriteBytesAt(String ref, Uint8List bytes) async {
  final tmp = '$ref.tmp';
  try {
    final tmpFile = File(tmp);
    await tmpFile.parent.create(recursive: true);
    await tmpFile.writeAsBytes(bytes, flush: true);
    try {
      await tmpFile.rename(ref);
    } catch (_) {
      // rename 跨卷失败时退化为普通写。
      await File(ref).writeAsBytes(bytes, flush: true);
      try {
        await tmpFile.delete();
      } catch (_) {
        // 临时文件删不掉不影响结果（下次写入会覆盖）。
      }
    }
    return ref;
  } catch (_) {
    return null;
  }
}

/// 读整个资源（[maxBytes] 只取前缀，用于头部探测）；失败返回 null。
Future<Uint8List?> platformReadBytes(String ref, {int? maxBytes}) async {
  RandomAccessFile? handle;
  try {
    final file = File(ref);
    if (!await file.exists()) return null;
    if (maxBytes == null) return await file.readAsBytes();
    handle = await file.open();
    return await handle.read(maxBytes);
  } catch (_) {
    return null;
  } finally {
    try {
      await handle?.close();
    } catch (_) {
      // 关闭失败不影响已经读到的字节。
    }
  }
}

Future<bool> platformExists(String ref) async {
  try {
    return await File(ref).exists();
  } catch (_) {
    return false;
  }
}

/// 同步版本：给「首帧必须先判有没有」的显示层用（列表缩略图）。
bool platformExistsSync(String ref) {
  try {
    return File(ref).existsSync();
  } catch (_) {
    return false;
  }
}

Future<int?> platformLength(String ref) async {
  try {
    return await File(ref).length();
  } catch (_) {
    return null;
  }
}

/// 同步长度：`ByteSource.length` 在同步 getter 里要用（文件不存在返回 null）。
int? platformLengthSync(String ref) {
  try {
    return File(ref).lengthSync();
  } catch (_) {
    return null;
  }
}

/// 按偏移读一段（标签解析的尾部读取）。失败 / 越界给空，绝不抛。
Future<Uint8List> platformReadRange(String ref, int offset, int count) async {
  if (offset < 0 || count <= 0) return Uint8List(0);
  RandomAccessFile? handle;
  try {
    handle = await File(ref).open();
    await handle.setPosition(offset);
    return await handle.read(count);
  } catch (_) {
    return Uint8List(0);
  } finally {
    try {
      await handle?.close();
    } catch (_) {
      // 关闭失败不影响本次读取结果。
    }
  }
}

/// 内存里现成的字节：桌面端从不整文件驻留内存，恒为 null。
Uint8List? platformBytesSync(String ref) => null;

/// 资源的最后写入时间（毫秒）：歌词 / 译文磁盘缓存的 TTL 就按它算。
Future<int?> platformModifiedMs(String ref) async {
  try {
    final stat = await File(ref).stat();
    return stat.modified.millisecondsSinceEpoch;
  } catch (_) {
    return null;
  }
}

Future<void> platformDelete(String ref) async {
  try {
    final file = File(ref);
    if (await file.exists()) await file.delete();
  } catch (_) {
    // 删不掉不影响正确性（缓存可重建）。
  }
}

/// 交给播放内核 / 系统卡片的来源：桌面就是 file URI。
///
/// 只有「真的带 scheme 的完整 URI」才原样放行；**不能用 `Uri.hasScheme` 判断** ——
/// Windows 的 `C:\a.flac` 会被 `Uri.tryParse` 解析成 scheme=`c`（盘符被当成
/// 协议名），直接放行会得到一个 mpv / SMTC 都打不开的裸路径。
String platformPlayableUri(String ref) {
  if (ref.isEmpty) return ref;
  if (ref.startsWith('file:') ||
      ref.startsWith('blob:') ||
      ref.startsWith('data:') ||
      ref.contains('://')) {
    return ref;
  }
  return Uri.file(ref).toString();
}

/// 音频字节登记：桌面端不需要（引用已经是真实路径），原样返回。
///
/// [persist] 只有 Web 实现有意义（是否把字节写进 IndexedDB 供刷新后重建）；
/// 桌面端保留这个参数只是为了两份实现的签名逐字一致。
Future<String> platformRegisterAudio({
  required String ref,
  required Uint8List bytes,
  String mime = 'application/octet-stream',
  bool persist = true,
}) async => ref;

/// 交给播放内核的来源，必要时先做异步准备。
///
/// 桌面 / 移动的资源本来就是文件系统路径，同步就能给出 file URI；这一层异步
/// 只是为了让 Web 实现能从 IndexedDB 取回音频字节、重建刷新后失效的 Blob URL。
Future<String> platformEnsurePlayableUri(String ref) async =>
    platformPlayableUri(ref);

/// 封面显示用的图片源：桌面永远是磁盘文件。
ImageProvider? platformImageProvider(String ref) {
  if (ref.isEmpty) return null;
  return FileImage(File(ref));
}

/// 从图片缓存里踢掉某个封面（重刷同路径后必须踢，否则界面还拿旧解码结果）。
Future<void> platformEvictImage(String ref) async {
  try {
    await FileImage(File(ref)).evict();
  } catch (_) {
    // 文件不存在 / 没有图片缓存时无所谓。
  }
}

/// Web 专用：启动时预热资源表。桌面端没有这张表，直接返回。
Future<void> platformWarmAssets() async {}

/// Web 专用：清掉内存资源表。桌面端无操作。
void platformResetAssets() {}
