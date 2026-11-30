// lib/wave/spectrum_source.dart
//
// 频谱解析源的可替换边界（纯 Dart，不碰平台通道 / 文件系统）。
//
// 装配层的 `SpectrumState` 只认这个接口，不认具体实现：单测注入一个异步可控的
// 假源就能验「懒请求 / 换曲作废 / 缓存优先」的状态机，不必真的去解 FLAC、
// 也不必碰平台通道。两个方法与生产实现 `SpectrumPipeline` 的公开签名逐字一致。
//
// 桌面的真实实现是 `spectrum_pipeline.dart`（audio_decoder + FFT + 缓存）；
// Web 的实现是 `spectrum_pipeline_web.dart`（浏览器里没有离线 PCM 解码通道，
// 恒返回 null，频谱条走装饰波形）。
import 'spectrum_table.dart';

abstract class SpectrumSource {
  /// 只读已有缓存（不排队、不解码）；没有返回 null。
  Future<SpectrumFrameTable?> cached(String trackKey, String audioPath);

  /// 请求帧表：缓存命中直接读，否则入串行队列重算。
  Future<SpectrumFrameTable?> request(
    String trackKey,
    String audioPath, {
    bool prioritize = false,
  });
}

/// 支持**分段解析**的源（生产实现是 `SpectrumPipeline`）。
///
/// 整轨解析要先把整首歌解成 WAV 再算 FFT，打开歌词页后的一两秒里只能画
/// 装饰波形——用户看到的就是「先假后真」。分段解析先只解开头 8 秒（Windows
/// 实测 0.46s），再补 20 秒把覆盖拉到 28s，随后整轨在后台补全并落缓存：
/// 真频谱从几百毫秒起就有，整轨解码只负责替换成完整数据。
///
/// [SpectrumState] 用运行时类型判断决定走分段还是整轨：老测试里的假源只实现
/// [SpectrumSource]，行为与以前完全一致。
abstract class SpectrumWindowSource implements SpectrumSource {
  /// 解 [startMs, endMs) 这一段，返回带 [SpectrumFrameTable.startMs] 的窗口表。
  ///
  /// 起点越界（文件尾之后）返回 null；解码失败返回 null，不抛。
  /// 窗口请求走**独立于整轨解析的紧急通道**：用户切歌时，新歌的首段不能排在
  /// 上一首的整轨解码后面（那可能要几秒），否则又是「先假后真」。
  Future<SpectrumFrameTable?> requestWindow(
    String trackKey,
    String audioPath, {
    required int startMs,
    required int endMs,
    bool prioritize = false,
  });
}
