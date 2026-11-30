// lib/core/platform_files_web.dart
//
// 平台文件层的 Web 实现：浏览器没有「路径」，所以这里把**一个字节资源**虚拟成
// 一个字符串引用（`webdata/audio/<digest>/<名字>` 这类），字节本身放在三处：
//
//   * 内存表：本次会话的字节缓存。封面要同步拿到 ImageProvider、`existsSync`
//     要在首帧前给答案，都只能靠它；启动时由 [platformWarmAssets] 把 IndexedDB
//     里上次留下的小资源预热进来。
//   * IndexedDB（`light_music_assets` / `assets`）：封面、歌词缓存、译文缓存这类
//     「几十 KB 的小文件」的跨刷新持久层，启动时整体预热进内存。
//   * IndexedDB（`light_music_audio` / `audio`）：音频字节的跨刷新持久层。
//     **不预热**（一首无损几十 MB，整库读进内存会直接把页面拖垮），播放 / 探时长
//     时按 [platformEnsurePlayableUri] 从这条懒读出来，再临时建 Blob URL 交给
//     播放内核 —— 于是刷新之后歌还在列表里、点一下就能接着播。
//
// 与 `platform_files_io.dart` 导出的函数名 / 签名必须逐字一致（条件导出，
// 改一边必须改另一边）。任何 IndexedDB 异常都降级成「内存可用、持久化失效」，
// 绝不让一次存储失败把播放拖垮。
import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:flutter/painting.dart' show ImageProvider, MemoryImage;
import 'package:web/web.dart' as web;

/// 当前平台是不是浏览器。导入器据此决定建「真实路径句柄」还是「内存资源句柄」。
const bool platformIsWeb = true;

/// 本次会话的资源字节表（ref → bytes）。
final Map<String, Uint8List> _memory = <String, Uint8List>{};

/// 音频的 Blob URL 表（ref → blob:http://...）。刷新后失效，下次播放时由
/// [platformEnsurePlayableUri] 从音频库里取回字节重新建出来。
final Map<String, String> _blobUrls = <String, String>{};

/// 本次会话登记过的音频 MIME（ref → `audio/flac` 之类）。只用于「字节还在
/// 内存、但 Blob URL 丢了」那条兜底；从 IndexedDB 读出来的 Blob 自带 type。
final Map<String, String> _audioMimes = <String, String>{};

/// 目录 + 文件名 → 资源引用（Web 一律用 `/`，与虚拟路径的字面形状一致）。
String platformJoin(String directory, String name) => '$directory/$name';

/// 写一个资源：先落内存（同步可用），再尽力写 IndexedDB（跨刷新）。
Future<String?> platformWriteBytes(
  String directory,
  String name,
  Uint8List bytes,
) async {
  final ref = platformJoin(directory, name);
  _memory[ref] = bytes;
  _mtimes[ref] = DateTime.now();
  await _assetsDb.put(ref, bytes.toJS);
  return ref;
}

/// 按完整引用写一个资源：拆出目录 / 文件名后走同一条内存 + IndexedDB 路径。
/// Web 没有临时文件语义（IndexedDB 的一次 put 本身就是原子的）。
Future<String?> platformWriteBytesAt(String ref, Uint8List bytes) async {
  final cut = ref.lastIndexOf('/');
  return platformWriteBytes(
    cut < 0 ? '' : ref.substring(0, cut),
    cut < 0 ? ref : ref.substring(cut + 1),
    bytes,
  );
}

/// 读资源：内存命中直接返回；否则先查小资源库并回填内存，再查音频库。
///
/// 音频库那份**不回填内存**：一首无损几十 MB，按播放顺序缓存整库会直接把页面
/// 拖垮。需要整份字节的调用方（标签解析）用 [maxBytes] 只取需要的窗口，剩下的
/// 交给 [platformReadRange] 按块读。
Future<Uint8List?> platformReadBytes(String ref, {int? maxBytes}) async {
  var bytes = _memory[ref];
  if (bytes == null) {
    bytes = await _assetsDb.getBytes(ref);
    if (bytes != null) _memory[ref] = bytes;
  }
  if (bytes != null) {
    if (maxBytes == null || bytes.length <= maxBytes) return bytes;
    return Uint8List.sublistView(bytes, 0, maxBytes);
  }
  final blob = await _audioDb.getBlob(ref);
  if (blob == null) return null;
  final end = maxBytes == null || maxBytes >= blob.size ? blob.size : maxBytes;
  if (end <= 0) return Uint8List(0);
  return _blobRange(blob, 0, end);
}

/// 从音频 Blob 上切一段读成 Dart 字节（不把整首拷进内存）。
Future<Uint8List?> _blobRange(web.Blob blob, int start, int end) async {
  try {
    final buffer = await blob.slice(start, end).arrayBuffer().toDart;
    return buffer.toDart.asUint8List();
  } catch (_) {
    // Blob 读失败（被回收 / 浏览器拒绝）：当作这一块不存在。
    return null;
  }
}

Future<bool> platformExists(String ref) async {
  if (_memory.containsKey(ref)) return true;
  if (await _assetsDb.contains(ref)) return true;
  return _audioDb.contains(ref);
}

/// 同步判断只认内存表：启动时 [platformWarmAssets] 已经把 IndexedDB 预热进来了。
/// 音频不在预热范围（懒读），刷新后同步判定会先给 false，播放时再异步补上。
bool platformExistsSync(String ref) => _memory.containsKey(ref);

Future<int?> platformLength(String ref) async {
  final bytes = _memory[ref];
  if (bytes != null) return bytes.length;
  final assetBytes = await _assetsDb.getBytes(ref);
  if (assetBytes != null) return assetBytes.length;
  final blob = await _audioDb.getBlob(ref);
  return blob?.size;
}

/// 同步长度：只认内存表（音频导入时就在表里，标签解析走这条）。
int? platformLengthSync(String ref) => _memory[ref]?.length;

/// 按偏移读一段：内存 / 小资源命中就直接切；音频资源从 Blob 上切，
/// 不为了读 4KB 把整首无损读进内存。
Future<Uint8List> platformReadRange(String ref, int offset, int count) async {
  if (offset < 0 || count <= 0) return Uint8List(0);
  var bytes = _memory[ref];
  if (bytes == null) {
    bytes = await _assetsDb.getBytes(ref);
    if (bytes != null) _memory[ref] = bytes;
  }
  if (bytes != null) {
    if (offset >= bytes.length) return Uint8List(0);
    var want = count;
    if (offset + want > bytes.length) want = bytes.length - offset;
    return Uint8List.sublistView(bytes, offset, offset + want);
  }
  final blob = await _audioDb.getBlob(ref);
  if (blob == null || offset >= blob.size) return Uint8List(0);
  final end = offset + count > blob.size ? blob.size : offset + count;
  return await _blobRange(blob, offset, end) ?? Uint8List(0);
}

/// 内存里现成的整份字节：Web 端导入时已经把音频读进来了，标签解析零拷贝。
Uint8List? platformBytesSync(String ref) => _memory[ref];

/// 资源写入时间（毫秒）：IndexedDB 没有文件 mtime，这里按写入时刻记一张表。
/// 没记到的（例如预热进来的旧缓存）当作「刚写下」—— TTL 不再失效，缓存本来
/// 就是 best effort，宁可多用一次也不该让整批缓存一启动就过期。
Future<int?> platformModifiedMs(String ref) async =>
    (_mtimes[ref] ?? DateTime.now()).millisecondsSinceEpoch;

/// 资源写入时刻表（ref → 时刻），只活在本次会话里。
final Map<String, DateTime> _mtimes = <String, DateTime>{};

Future<void> platformDelete(String ref) async {
  _memory.remove(ref);
  _mtimes.remove(ref);
  _audioMimes.remove(ref);
  final url = _blobUrls.remove(ref);
  if (url != null) {
    try {
      web.URL.revokeObjectURL(url);
    } catch (_) {
      // 撤销失败不影响后续播放（旧的 blob URL 只是暂时占内存）。
    }
  }
  await _assetsDb.delete(ref);
  await _audioDb.delete(ref);
}

/// 交给播放内核的来源：media_kit 的 Web 实现把 URI 直接塞进 `<audio>` 的 src，
/// 所以这里给的是本次会话已经建好的 Blob URL。刷新后这里先返回空串；
/// 播放 / 探时长必须走异步的 [platformEnsurePlayableUri]（会从音频库重建）。
String platformPlayableUri(String ref) => _blobUrls[ref] ?? '';

/// 确保一个音频引用有可以直接播放的 URI。
///
/// 三种来源按优先级取：
///   1. 本次会话已建好的 Blob URL（重复播放不重建）；
///   2. 内存里现成的字节（刚导入、还没落库成功的情况）；
///   3. IndexedDB 音频库里上次刷新前留下的 Blob（正常冷启动走这条）。
///
/// 都拿不到就返回空串 —— 调用方按「来源不可播」处理（老版本网页导入的曲目
/// 没有字节落库，重新选一次同一个文件即可恢复）。
Future<String> platformEnsurePlayableUri(String ref) async {
  final cached = _blobUrls[ref];
  if (cached != null && cached.isNotEmpty) return cached;
  final bytes = _memory[ref];
  if (bytes != null && bytes.isNotEmpty) {
    return _createBlobUrl(ref, bytes, _audioMimes[ref] ?? _mimeForRef(ref));
  }
  final blob = await _audioDb.getBlob(ref);
  if (blob == null) return '';
  return _installBlobUrl(ref, blob);
}

/// 登记音频字节：留一份内存（给标签解析 / 时长探测读），并建一个 Blob URL 给播放。
///
/// [persist] 默认把字节写进音频库（跨刷新）。睡眠声景这类「刷新后重新生成即可」
/// 的一次性 WAV 传 false，不占用户的持久化配额。
Future<String> platformRegisterAudio({
  required String ref,
  required Uint8List bytes,
  String mime = 'application/octet-stream',
  bool persist = true,
}) async {
  _memory[ref] = bytes;
  _audioMimes[ref] = mime;
  final blob = _makeAudioBlob(bytes, mime);
  if (blob != null) {
    _installBlobUrl(ref, blob);
    if (persist) {
      try {
        // 同一个 Blob 既挂 URL 又落库：不再为持久化多拷一份几十 MB 的字节。
        await _audioDb.put(ref, blob);
      } catch (_) {
        // 配额满 / 浏览器禁用存储：内存那份和 Blob URL 已经可用，只是刷新后会丢。
      }
    }
  }
  return ref;
}

/// 用字节建 Blob，失败返回 null（极端内存压力），绝不抛。
web.Blob? _makeAudioBlob(Uint8List bytes, String mime) {
  try {
    final parts = <JSAny>[bytes.toJS].toJS;
    return web.Blob(parts, web.BlobPropertyBag(type: mime));
  } catch (_) {
    return null;
  }
}

/// 把 Blob 换成一个可播的 URL，并替换同一 ref 上旧的 URL。失败返回空串。
String _installBlobUrl(String ref, web.Blob blob) {
  final previous = _blobUrls.remove(ref);
  if (previous != null) {
    try {
      web.URL.revokeObjectURL(previous);
    } catch (_) {
      // 撤销失败不影响新 URL。
    }
  }
  try {
    final url = web.URL.createObjectURL(blob);
    _blobUrls[ref] = url;
    return url;
  } catch (_) {
    return '';
  }
}

/// 用内存字节建（或替换）Blob URL。失败返回空串，绝不抛。
String _createBlobUrl(String ref, Uint8List bytes, String mime) {
  final blob = _makeAudioBlob(bytes, mime);
  if (blob == null) return '';
  return _installBlobUrl(ref, blob);
}

/// 引用最后一段的扩展名 → MIME。与导入侧的映射同一张表；只用于「内存里还有
/// 字节、但这次会话没记 mime」的兜底，认不出就按 audio/mpeg。
String _mimeForRef(String ref) {
  final cut = ref.lastIndexOf('/');
  final name = cut < 0 ? ref : ref.substring(cut + 1);
  final dot = name.lastIndexOf('.');
  final ext = dot > 0 && dot < name.length - 1
      ? name.substring(dot + 1).toLowerCase()
      : '';
  switch (ext) {
    case 'flac':
      return 'audio/flac';
    case 'wav':
      return 'audio/wav';
    case 'm4a':
    case 'mp4':
      return 'audio/mp4';
    case 'aac':
      return 'audio/aac';
    case 'ogg':
    case 'oga':
    case 'opus':
      return 'audio/ogg';
    default:
      return 'audio/mpeg';
  }
}

/// 封面显示：只从内存表取（封面写入 / 预热之后都在表里）。
ImageProvider? platformImageProvider(String ref) {
  final bytes = _memory[ref];
  if (bytes == null || bytes.isEmpty) return null;
  return MemoryImage(bytes);
}

Future<void> platformEvictImage(String ref) async {
  final bytes = _memory[ref];
  if (bytes == null) return;
  try {
    await MemoryImage(bytes).evict();
  } catch (_) {
    // 图片缓存里没有这一张时无所谓。
  }
}

/// 启动预热：把小资源库里所有资源读进内存，之后同步读 / 同步判存在都成立。
///
/// 音频库**不预热**（见文件头）：只把封面、歌词、译文这些几十 KB 的小文件读进来。
/// 顺手申请一次持久化权限，尽量别让浏览器在磁盘紧张时把整库音频回收掉。
Future<void> platformWarmAssets() async {
  unawaited(_requestPersistentStorage());
  final keys = await _assetsDb.keys();
  for (final key in keys) {
    if (_memory.containsKey(key)) continue;
    final bytes = await _assetsDb.getBytes(key);
    if (bytes != null) _memory[key] = bytes;
  }
}

/// 申请持久化存储（Chrome 不会弹窗，按站点互动度自动决定；失败就算了）。
Future<void> _requestPersistentStorage() async {
  try {
    await web.window.navigator.storage.persist().toDart;
  } catch (_) {
    // 不支持 / 被拒绝：不影响使用，只是浏览器空间紧张时可能回收。
  }
}

/// 清空内存表（只影响本会话，不动 IndexedDB）。
void platformResetAssets() {
  _memory.clear();
  _audioMimes.clear();
  for (final url in _blobUrls.values) {
    try {
      web.URL.revokeObjectURL(url);
    } catch (_) {
      // 忽略。
    }
  }
  _blobUrls.clear();
}

/// 小资源库（封面 / 歌词缓存 / 译文缓存）：启动时整体预热进内存。
final _Idb _assetsDb = _Idb('light_music_assets', 'assets');

/// 音频库：只在播放 / 探时长时懒读，绝不预热。
final _Idb _audioDb = _Idb('light_music_audio', 'audio');

/// IndexedDB 的最小封装：一个库、一个 object store，键是字符串、值是 JS 值。
///
/// 所有方法都不抛：打不开 / 配额满 / 浏览器禁用了存储，一律当作「这层不存在」，
/// 内存表继续工作。
class _Idb {
  _Idb(this.dbName, this.storeName);

  final String dbName;
  final String storeName;

  web.IDBDatabase? _db;
  bool _unavailable = false;

  Future<web.IDBDatabase?> open() async {
    final cached = _db;
    if (cached != null) return cached;
    if (_unavailable) return null;
    try {
      final request = web.window.indexedDB.open(dbName);
      final completer = Completer<web.IDBDatabase?>();
      request.onupgradeneeded = ((web.Event _) {
        final db = request.result as web.IDBDatabase?;
        if (db == null) return;
        if (!db.objectStoreNames.contains(storeName)) {
          db.createObjectStore(storeName);
        }
      }).toJS;
      request.onsuccess = ((web.Event _) {
        if (!completer.isCompleted) {
          completer.complete(request.result as web.IDBDatabase?);
        }
      }).toJS;
      request.onerror = ((web.Event _) {
        if (!completer.isCompleted) completer.complete(null);
      }).toJS;
      request.onblocked = ((web.Event _) {
        if (!completer.isCompleted) completer.complete(null);
      }).toJS;
      final db = await completer.future;
      _db = db;
      if (db == null) _unavailable = true;
      return db;
    } catch (_) {
      _unavailable = true;
      return null;
    }
  }

  Future<void> put(String key, JSAny value) async {
    final db = await open();
    if (db == null) return;
    try {
      final tx = db.transaction(storeName.toJS, 'readwrite');
      tx.objectStore(storeName).put(value, key.toJS);
      await _settle(tx);
    } catch (_) {
      // 配额 / 事务失败：内存那份已经写好了，这里只是持久化没成。
    }
  }

  Future<JSAny?> get(String key) async {
    final db = await open();
    if (db == null) return null;
    try {
      final tx = db.transaction(storeName.toJS, 'readonly');
      return await _request(tx.objectStore(storeName).get(key.toJS));
    } catch (_) {
      return null;
    }
  }

  Future<Uint8List?> getBytes(String key) async {
    final result = await get(key);
    if (result == null) return null;
    if (result.isA<JSUint8Array>()) return (result as JSUint8Array).toDart;
    // 老版本存过 base64 字符串之类：当作没有，避免脏数据把类型判断带崩。
    return null;
  }

  Future<web.Blob?> getBlob(String key) async {
    final result = await get(key);
    if (result == null) return null;
    return result.isA<web.Blob>() ? result as web.Blob : null;
  }

  Future<bool> contains(String key) async {
    final db = await open();
    if (db == null) return false;
    try {
      final tx = db.transaction(storeName.toJS, 'readonly');
      final result = await _request(tx.objectStore(storeName).count(key.toJS));
      if (result == null) return false;
      return result.isA<JSNumber>() && (result as JSNumber).toDartInt > 0;
    } catch (_) {
      return false;
    }
  }

  Future<List<String>> keys() async {
    final db = await open();
    if (db == null) return const [];
    try {
      final tx = db.transaction(storeName.toJS, 'readonly');
      final result = await _request(tx.objectStore(storeName).getAllKeys());
      final keys = <String>[];
      if (result != null && result.isA<JSArray<JSAny?>>()) {
        final list = result as JSArray<JSAny?>;
        for (var i = 0; i < list.length; i += 1) {
          final item = list[i];
          if (item != null && item.isA<JSString>()) {
            keys.add((item as JSString).toDart);
          }
        }
      }
      return keys;
    } catch (_) {
      return const [];
    }
  }

  Future<void> delete(String key) async {
    final db = await open();
    if (db == null) return;
    try {
      final tx = db.transaction(storeName.toJS, 'readwrite');
      tx.objectStore(storeName).delete(key.toJS);
      await _settle(tx);
    } catch (_) {
      // 同 put：持久层删不掉不影响内存里的语义。
    }
  }

  Future<JSAny?> _request(web.IDBRequest request) {
    final completer = Completer<JSAny?>();
    request.onsuccess = ((web.Event _) {
      if (!completer.isCompleted) completer.complete(request.result);
    }).toJS;
    request.onerror = ((web.Event _) {
      if (!completer.isCompleted) completer.complete(null);
    }).toJS;
    return completer.future;
  }

  Future<void> _settle(web.IDBTransaction tx) {
    final completer = Completer<void>();
    tx.oncomplete = ((web.Event _) {
      if (!completer.isCompleted) completer.complete();
    }).toJS;
    tx.onerror = ((web.Event _) {
      if (!completer.isCompleted) completer.complete();
    }).toJS;
    return completer.future;
  }
}
