// lib/wave/spectrum.dart
//
// 频谱层的统一入口：模型（帧表）+ 接口在纯 Dart 文件里，两种实现按平台二选一。
//
//   * 桌面 / 移动 → `spectrum_pipeline.dart`（audio_decoder + isolate + FFT + 缓存）；
//   * Web        → `spectrum_pipeline_web.dart`（恒 null，装饰回退）。
//
// 其它文件只 import 这个文件，不要直接 import 两个实现之一 —— 直接 import
// `spectrum_pipeline.dart` 会把 `dart:io` 与平台通道拖进 Web 编译图。
export 'spectrum_source.dart';
export 'spectrum_table.dart';
export 'spectrum_pipeline.dart'
    if (dart.library.js_interop) 'spectrum_pipeline_web.dart';
