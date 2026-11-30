// lib/core/app_paths_web.dart
//
// Web 端没有「应用支持目录」：浏览器不给真实路径，所有持久化都落到
// IndexedDB / localStorage。这里给一个稳定的**虚拟前缀**，上层继续按
// `<dataDirectory>/covers` 这样的形状拼引用即可，平台文件层（
// `platform_files_web.dart`）会把它当成键的一部分。
//
// 前缀必须恒定：曲目档案里存着的封面引用就是 `webdata/covers/<id>.jpg`，
// 换一个值会让老档案里的封面全部失效。
const String kWebDataDirectory = 'webdata';

Future<String> resolveDataDirectory() async => kWebDataDirectory;
