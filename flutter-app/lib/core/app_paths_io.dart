// lib/core/app_paths_io.dart
//
// 桌面 / 移动的数据目录：沿用 `path_provider` 的应用支持目录（与改造前逐字一致，
// 老档案的封面路径、曲库文件都还在原地）。
import 'package:path_provider/path_provider.dart';

Future<String> resolveDataDirectory() async {
  final support = await getApplicationSupportDirectory();
  return support.path;
}
