// lib/core/file_picking.dart
//
// 文件 / 文件夹选择：**唯一** import `file_picker` 的地方。
//
// 界面层只认这两个函数，所以 widget 测试注入回调后完全不碰原生选择器；
// 将来换平台实现（或换成自绘选择器）也只改这一处。
//
// 取消与平台报错一律归一成「空结果」：调用方据此直接返回、不弹任何提示 ——
// 导入服务对空结果与不支持的格式另有自己的处理。
//
// **Web 的返回形态不同**：浏览器不给文件路径（`PlatformFile.path` 恒为 null），
// 只给字节。所以 Web 上这里先把字节登记进平台资源层（建 Blob URL 供本次播放，
// 同时落 IndexedDB 音频库供刷新后重建），再返回一个稳定的资源引用
// （`webdata/audio/<摘要>/<文件名>`）；导入链路与桌面完全共用，只是把「路径」
// 换成了「引用」。桌面仍返回真实路径。
import 'package:crypto/crypto.dart' as crypto;
import 'package:file_picker/file_picker.dart';

import '../playback/play_error.dart'
    show extensionOf, kAudioExtensions, kLyricsExtensions;
import 'platform_files.dart';

/// Web 端音频资源目录（与 `app_paths_web.dart` 的虚拟数据目录一致）。
const String _webAudioDirectory = 'webdata/audio';

/// 多选音频文件（以及手动歌词 `.lrc`），返回真实文件系统路径。
///
/// 扩展名白名单是音频白名单 + [kLyricsExtensions]：手动 `.lrc` 走的就是这个
/// 选择器（T12），用户一次挑一堆「歌 + 对应歌词」时不必开两次对话框。
/// 挑进来的 `.lrc` 由 `ImportService.importPaths` 分流到手动歌词那一路，
/// **不**会进播放列表 —— 白名单放宽不等于播放白名单放宽。
/// Android 上选择器可能给缓存副本的路径，那也照用 —— 导入本来就要复制 / 落库。
/// 取消或平台报错时返回空列表。
///
/// Web 上返回的是资源引用（见文件头），每个都已在平台层登记好字节与 Blob URL。
Future<List<String>> pickAudioFiles() async {
  try {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: [...kAudioExtensions, ...kLyricsExtensions].toList()
        ..sort(),
    );
    final paths = <String>[];
    for (final file in files) {
      if (platformIsWeb) {
        // file_picker 13.x 的 PlatformFile 统一走 readAsBytes()：桌面读盘、
        // Web 读浏览器给的 File 句柄。这里只在 Web 分支读，桌面仍只拿路径。
        final bytes = await file.readAsBytes();
        if (bytes.isEmpty) continue;
        final name = file.name.isEmpty ? 'audio-${bytes.length}' : file.name;
        // 同名不同内容的两个文件不能撞同一个 id：摘要前 8 位单独占一层目录。
        // **不要**把摘要拼进文件名（`<digest>-<name>`）：引用最后一段会被当作
        // 展示名，`splitArtistTitle` 于是把摘要当歌手、把歌手名当曲名 —— 摘要
        // 进目录就能让最后一段保持原样。
        final digest = crypto.sha1.convert(bytes).toString().substring(0, 8);
        final ref = platformJoin(_webAudioDirectory, '$digest/$name');
        final extension = extensionOf(name);
        final isLyrics = kLyricsExtensions.contains(extension);
        if (isLyrics) {
          // 歌词文件只要字节可读（manual_lyrics 走平台层读），不需要 Blob URL。
          await platformWriteBytes(_webAudioDirectory, '$digest/$name', bytes);
        } else {
          await platformRegisterAudio(
            ref: ref,
            bytes: bytes,
            mime: _mimeFor(extension),
          );
        }
        paths.add(ref);
        continue;
      }
      final path = file.path;
      if (path != null && path.isNotEmpty) paths.add(path);
    }
    return paths;
  } catch (_) {
    // 平台通道异常（缺少插件 / 权限被拒 / 选择器自己崩了）不该冒到界面层
    return const [];
  }
}

/// 选一个目录，返回目录 URI；取消或平台报错时返回 null。
///
/// Android 上是 SAF `content://` 目录树 URI（应用真正能读的形态），交给
/// `saf_bridge.dart` 复制成本地文件后再导入；其它平台是 `file` URI，
/// `uri.toFilePath()` 即本地路径。
/// **Web 恒为 null**：浏览器没有目录选择（也没有可供导入器枚举的目录树），
/// 界面据此给一句「网页版请多选文件」的提示。
Future<Uri?> pickAudioFolder() async {
  if (platformIsWeb) return null;
  try {
    final uri = await FilePicker.pickDirectory();
    return (uri == null || uri.toString().isEmpty) ? null : uri;
  } catch (_) {
    return null;
  }
}

/// 扩展名 → Blob 的 MIME（与 `ImportService._mimeFor` 同一张表；两处都是
/// 「白名单之后的小映射」，没必要为它互相依赖）。
String _mimeFor(String extension) {
  switch (extension) {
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
