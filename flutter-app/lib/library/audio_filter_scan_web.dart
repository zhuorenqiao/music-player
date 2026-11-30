// lib/library/audio_filter_scan_web.dart
//
// 目录扫描的 Web 实现：浏览器**没有目录路径**这个概念，`<input webkitdirectory>`
// 交给 JS 的也是一组 File 对象、不是可枚举的树。所以这里恒返回空列表。
//
// 界面上 Web 端已经不提供「选择整个文件夹」这个入口（`drawer_menu.dart` 按
// `kIsWeb` 把那一行裁掉，「添加音乐」直接选文件），这里留着只是给导出签名补齐：
// 条件导出的两份实现符号必须一致，且万一有别的调用点误调，也只是「扫到 0 首」
// 而不是编译期报错。主路径始终是多选文件导入。
//
// 为什么不做 webkitdirectory：Flutter 的文件选择器（file_picker）在 Web 上不暴露
// 目录选择；自己接一个 `<input>` 需要把几百个 File 逐个读成字节再登记，收益
// 只是一句「从文件夹添加」的副标题，却要维护一套 DOM 互操作。这一版先不做。
import 'audio_filter.dart' show ScannedAudio;

Future<List<ScannedAudio>> scanAudioDirectory(
  String root, {
  int maxFiles = 2000,
  bool recursive = true,
}) async => const [];
