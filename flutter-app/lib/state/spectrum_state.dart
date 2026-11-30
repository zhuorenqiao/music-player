// lib/state/spectrum_state.dart
//
// 实时频谱的**调度层**（M3 验收文档 D.3 的遗留项）。
//
// T8 的 [SpectrumPipeline] 能把音频文件解成 [SpectrumFrameTable]，T9 的
// WaveSource 能按 positionSeconds 取帧，T11 的 WaveStrip 留好了 `frameTable`
// 入参 —— 本件是「谁在什么时候去要这张表」的那个人。
//
// 懒启动 + 缓存优先 + 换曲作废的基本盘不变，**解析粒度改成「首段优先 + 整轨补全」**：
//
//   歌词页可见 + 有本地曲目
//     → 先读磁盘缓存（异步、不解码、不排队）
//     → 命中：整表直接挂上（老路径，毫秒级）
//     → 未命中：先只解开头 [kFirstWindowMs]，立刻出真频谱；再补 [kWindowMs]
//       把覆盖拉到 28s；随后整轨一次性解码替换成完整表并落缓存
//
// 为什么必须分段：旧实现是「整首 convertToWav → 整首 FFT」。4 分钟的歌在
// 安卓上要解出几十 MB 临时 WAV 再算 4000+ 帧，打开歌词页后的一两秒里只能画
// 装饰正弦波 —— 用户看到的就是「先假后真、过一阵子才随音乐律动」。分段后
// 第一段只有 8 秒音频，出真谱的延迟从「整首解码」降到几百毫秒。
//
// 为什么只分两段就转整轨：Windows 的 MediaFoundation 对 FLAC 的 seek 会从头
// 解到目标位置，一段段补到曲尾会累积几十秒解码；28s 的覆盖已经足够撑到整轨
// （3~5s）到达，两条路径都留着，哪个平台都不吃亏。
//
// 六条约束（每条都有用例钉）：
//
// 1. **懒**。只有歌词页真的打开才解析。首页那颗 WaveStrip 是隐藏的。
//
// 2. **换曲立刻作废在途结果**。用单调递增的 generation 号：请求发出后立刻
//    切歌，旧歌的分段回来时世代已经变了，绝不能把旧表挂到新歌上。
//
// 3. **缓存优先**。`cached()` 只读 .bin、不入队列、不解码；命中就直接用，
//    这样第二次打开同一首歌是毫秒级。只有 miss 才走分段。
//
// 4. **降级不打扰**。SAF / content:// 这类 dart:io 读不到的句柄直接跳过；
//    首段解码失败会退回整轨 request（老路径），再失败才 [isFallback] 置真，
//    WaveStrip 继续画装饰形状。
//
// 5. **表只覆盖「已解出来的区间」**。分段是一张窗口表（带 startMs），追加时
//    接缝用一帧补齐；seek 到窗口外就整表换成新位置的窗口，不拿旧段的边缘帧
//    冒充。WaveSource 用 [SpectrumFrameTable.covers] 判覆盖，段外走装饰。
//
// 6. **整轨才落缓存**。窗口表（startMs != 0）不能序列化（缓存头没有起点），
//    所以窗口只负责「马上能画」，最终由整轨 request 写入 startMs=0 的完整表，
//    格式与老缓存完全一致（v2），老缓存不需要失效。
//
// 帧表本身不进 ChangeNotifier 的 value：它是纯数据，由 [frameTableFor] 按
// 曲目 id 取，界面用 `watch<SpectrumState>()` 只在「段到货 / 表被换掉」时重建。
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../playback/track.dart';
import '../playback/track_handle.dart';
import '../wave/spectrum.dart';

/// 哪些句柄值得交给离线解码器。
///
/// `FilePathHandle.canProbeDuration` 是现成的同款能力位（audio_decoder 在
/// Windows 上走 Media Foundation SourceReader，只认本地文件路径），复用它，
/// 不另造一套判据。SAF 的 `content://` 会返回 false。
bool canDecodeSpectrum(TrackHandle handle) => handle.canProbeDuration;

/// 频谱帧表的调度状态。应用生命周期内常驻，由组合根持有、经 provider 下发。
class SpectrumState extends ChangeNotifier {
  SpectrumState({required this.source});

  /// 解析源（生产是 [SpectrumPipeline]，测试注入假源）。
  final SpectrumSource source;

  /// 第一段的时长（ms）。必须**短**：这一段就是「一打开歌词页能不能立刻
  /// 随音乐动」的等待时间。8 秒音频在 Windows 实测 0.47s、手机上通常更短。
  static const int kFirstWindowMs = 8000;

  /// 第二段的时长（ms）。把覆盖拉到 28 秒，足够撑到整轨解码（3~5s）完成；
  /// 再长就要多等一次 Windows 的 seek（MediaFoundation 对 FLAC 会从头解码）。
  static const int kWindowMs = 20000;

  /// 相邻两段之间允许的最长空档（ms）。trimAudio 按同步帧切，接缝处可能
  /// 丢几十毫秒；超过这个值说明不是「接缝」而是 seek 了，直接换表。
  static const int kMaxAppendGapMs = 600;

  /// 当前该显示的那张表；null = 装饰回退。
  SpectrumFrameTable? _table;

  /// 这张表属于哪首曲目（防止把旧表挂到新歌上）。
  String _tableTrackId = '';

  /// 单调递增的世代。每次换曲/关页都 +1，在途结果回来时比对。
  int _generation = 0;

  /// 当前曲目是否处于「明确降级」状态（没有句柄 / 首段和整轨都失败）。
  bool _fallback = false;

  /// 歌词页是否可见；只有可见时才解析。
  bool _visible = false;

  /// 当前曲目（可能为 null）。
  Track? _current;

  /// 正在排队/解码的曲目 id，避免同一首重复入队。首段到货后清空
  /// （`isLoading` 的语义是「还没出真谱」，不是「后台还在补段」）。
  String _inFlightId = '';

  /// 窗口/整轨解析是否还在后台跑（与 [_inFlightId] 分开：首段到货后还在补）。
  bool _streaming = false;

  /// 最近一次播放进度（秒）。只用于「seek 到远处时把下一段跳过去」，
  /// 不参与取帧 —— 取帧由 WaveSource 自己按每帧的视觉时钟算。
  double _position = 0;

  /// 当前显示用的帧表。null = 走装饰回退。
  SpectrumFrameTable? get frameTable => _table;

  /// [frameTable] 所属曲目 id；空串表示没有表。
  String get tableTrackId => _tableTrackId;

  /// 是否处于显式降级（spec §10.2：状态行可以据此说明「当前非真实频谱」）。
  bool get isFallback => _fallback;

  /// 是否正在解析首段（供状态行/测试观察，不驱动动画）。
  bool get isLoading => _inFlightId.isNotEmpty;

  /// 后台补全是否还在跑（测试观察用）。
  bool get isStreaming => _streaming;

  /// 取某首曲目该用的帧表：id 不匹配一律给 null。
  ///
  /// WaveStrip 用它而不是直接读 [frameTable]，这样换曲那一帧即使新表还没到，
  /// 也绝不会短暂画出上一首歌的频谱（串歌）。
  SpectrumFrameTable? frameTableFor(String trackId) =>
      trackId.isNotEmpty && trackId == _tableTrackId ? _table : null;

  SpectrumWindowSource? get _windowSource =>
      source is SpectrumWindowSource ? source as SpectrumWindowSource : null;

  /// 歌词页开合变化。装配层把它接到 [LyricsPageController] 上。
  ///
  /// 关页时**清掉表**并作废在途请求：下次打开重新走一遍「缓存 → 分段」，
  /// 顺带让这次会话内被换掉的文件（mtime/size 变了）能重新命中正确的指纹。
  void setVisible(bool visible) {
    if (_visible == visible) return;
    _visible = visible;
    if (!visible) {
      _bumpGeneration();
      _clearTable();
      return;
    }
    _ensureForCurrent();
  }

  /// 当前曲目变化（播放视图的语义快照变了）。
  ///
  /// 同一个活对象、同一份句柄就跳过 —— 标签回填会原地改 Track 的字段，
  /// 那不是换歌，不该把已经到货的帧表作废。
  void setCurrent(Track? track) {
    final oldId = _current?.id ?? '';
    final newId = track?.id ?? '';
    final oldPath = _current == null ? '' : _audioPathOf(_current!);
    final newPath = track == null ? '' : _audioPathOf(track);
    _current = track;
    if (oldId == newId && oldPath == newPath) return;
    // 换曲就是新时间轴：进度从 0 起算。装配层随后会用播放器的进度覆盖它，
    // 续播/中途打开歌词页时首段会直接从当前位置附近开始解。
    _position = 0;
    _bumpGeneration();
    _clearTable();
    if (_visible) _ensureForCurrent();
  }

  /// 播放进度变化（装配层把它接到 `player.position` 上，约 4Hz）。
  ///
  /// 只在首段还没回来时用来调整第二段的起点（用户刚打开就 seek 到远处）；
  /// 整轨补全覆盖全曲之后不再需要它。
  void notePosition(double seconds) {
    if (!seconds.isFinite) return;
    _position = seconds;
  }

  /// 手动清缓存后重算（将来接「重新分析」入口用）。
  void invalidate() {
    _bumpGeneration();
    _clearTable();
    if (_visible) _ensureForCurrent();
  }

  void _bumpGeneration() {
    _generation += 1;
    _inFlightId = '';
    _streaming = false;
  }

  void _clearTable() {
    final had = _table != null;
    _table = null;
    _tableTrackId = '';
    _fallback = false;
    if (had) notifyListeners();
  }

  /// 播控视图的语义变化都会走到这里；只有 id/句柄真的变了才重排。
  void _ensureForCurrent() {
    final track = _current;
    if (track == null || !_visible) return;
    if (_streaming || _inFlightId.isNotEmpty) return;
    if (_tableTrackId == track.id && _table != null) return;
    final path = _audioPathOf(track);
    if (path.isEmpty || !canDecodeSpectrum(track.handle)) {
      // 没有可解码的本地来源：显式降级，别排队白等。
      _inFlightId = '';
      _fallback = true;
      notifyListeners();
      return;
    }

    final generation = _generation;
    _inFlightId = track.id;
    // 不 await：解析是后台的事，界面照常先画装饰形状。
    unawaited(_load(track, path, generation));
  }

  /// 结果是否已经作废。
  ///
  /// **不能把 `_inFlightId` 当有效性条件**：首段到货后 `_inFlightId` 就清空了
  /// （`isLoading` 的语义是「还没出真谱」），但后续窗口和整轨补全还要继续跑。
  bool _stale(int generation, String id) {
    return generation != _generation ||
        !_visible ||
        _current?.id != id;
  }

  Future<void> _load(Track track, String path, int generation) async {
    final id = track.id;
    try {
      // 缓存优先：只读 .bin，不解码、不排队。
      final cached = await source.cached(id, path);
      if (_stale(generation, id)) return;
      if (cached != null) {
        _publish(cached, id, generation);
        return;
      }
      final windowSource = _windowSource;
      if (windowSource != null) {
        await _stream(track, path, generation, windowSource);
        return;
      }
      // 老路径（纯 [SpectrumSource] 的假源 / 未来别的实现）：整轨解析。
      final table = await source.request(id, path, prioritize: true);
      if (_stale(generation, id)) return;
      _publish(table, id, generation);
    } catch (_) {
      // 源自己已经保证不抛，这里只兜「假源/平台通道意外抛」这一种。
      if (_stale(generation, id)) return;
      _publish(null, id, generation);
    }
  }

  /// 两段窗口 + 整轨补全。
  ///
  /// 首段 0~8s 先出真谱（Windows 实测 0.46s，安卓更快），第二段把覆盖拉到
  /// 28s；随后整轨一次性解码替换，同时由 [SpectrumSource.request] 落缓存。
  ///
  /// 为什么不再一段段解到曲尾：Windows 的 MediaFoundation 对 FLAC 的 seek 会
  /// 从头解到目标位置（60s 处的 20s 窗口实测 1.7s），20s 一段补完整首歌累计要
  /// 解几十秒音频，既抢 CPU 又会拖住下一首的首段。28s 的窗口覆盖已经远大于
  /// 整轨解码耗时（3~5s），足够撑到真表到达。
  Future<void> _stream(
    Track track,
    String path,
    int generation,
    SpectrumWindowSource src,
  ) async {
    final id = track.id;
    _streaming = true;
    // 续播 / 中途打开歌词页：从当前位置附近开始，不从 0 解到几分钟。
    var nextStartMs = _position > 1.0 ? _windowStartAt(_position) : 0;
    try {
      for (var i = 0; i < 2; i++) {
        // 首段还在解的时候用户 seek 到了远处 → 第二段直接跟过去，别白解。
        if (i > 0 && _table != null && _tableTrackId == id) {
          final posMs = (_position * 1000).round();
          if (posMs > _table!.endMs + 1500 || posMs < _table!.startMs - 500) {
            nextStartMs = _windowStartAt(_position);
          }
        }
        final windowMs = i == 0 ? kFirstWindowMs : kWindowMs;
        final seg = await src.requestWindow(
          id,
          path,
          startMs: nextStartMs,
          endMs: nextStartMs + windowMs,
          // 两段都插队：切歌/刚打开歌词页时用户就在等这一段。
          prioritize: true,
        );
        if (_stale(generation, id) || !_streaming) return;
        if (seg == null || seg.frameCount == 0) {
          await _fallBackToFull(track, path, generation);
          return;
        }
        _appendSegment(seg, id, generation);
        if (_stale(generation, id)) return;
        nextStartMs = seg.endMs;
      }
      // 窗口只覆盖 28s：整轨在后台补全（缓存也由 request 负责落盘）。
      final full = await source.request(id, path, prioritize: true);
      if (_stale(generation, id)) return;
      _streaming = false;
      if (full != null) {
        _table = full;
        _tableTrackId = id;
        _fallback = false;
      }
      _inFlightId = '';
      notifyListeners();
    } catch (_) {
      if (!_stale(generation, id)) {
        await _fallBackToFull(track, path, generation);
      }
    } finally {
      if (generation == _generation && _current?.id == id) {
        _streaming = false;
        if (_inFlightId == id) _inFlightId = '';
        notifyListeners();
      }
    }
  }

  /// 分段解析不可用/失败时退回整轨（老路径），至少中后段还能变真。
  Future<void> _fallBackToFull(
    Track track,
    String path,
    int generation,
  ) async {
    final id = track.id;
    _streaming = false;
    SpectrumFrameTable? table;
    try {
      table = await source.request(id, path, prioritize: true);
    } catch (_) {
      table = null;
    }
    if (_stale(generation, id)) return;
    _publish(table, id, generation);
    notifyListeners();
  }

  /// 把一段窗口表并进当前表（接缝补齐），或整表换成新窗口（seek 到远处）。
  void _appendSegment(SpectrumFrameTable seg, String id, int generation) {
    if (_stale(generation, id)) return;
    var table = seg;
    final current = _tableTrackId == id ? _table : null;
    if (current != null &&
        seg.startMs >= current.startMs &&
        seg.startMs - current.endMs <= kMaxAppendGapMs) {
      try {
        table = current.append(seg, maxGapMs: kMaxAppendGapMs);
      } catch (_) {
        // 缺口算出来超了（舍入/解码抖动）：这张窗口单独用，不硬拼。
        table = seg;
      }
    }
    _table = table;
    _tableTrackId = id;
    _fallback = false;
    // 首段已经能画真谱了：isLoading 到此为止（后台还会继续补段）。
    if (_inFlightId == id) _inFlightId = '';
    notifyListeners();
  }

  /// 以 [seconds] 为中心的窗口起点（对齐 50ms 帧网格，往前留 1 秒上下文）。
  int _windowStartAt(double seconds) {
    final ms = (seconds * 1000).round() - 1000;
    if (ms <= 0) return 0;
    return ms ~/ kFrameMs * kFrameMs;
  }

  void _publish(SpectrumFrameTable? table, String id, int generation) {
    if (_stale(generation, id)) return;
    _inFlightId = '';
    _streaming = false;
    _table = table;
    _tableTrackId = table == null ? '' : id;
    _fallback = table == null;
    notifyListeners();
  }

  /// 交给解码器的音频路径。
  ///
  /// 用 `handle.pathish` 而不是 `track.src`：前者对 FilePathHandle 是真实路径、
  /// 对 SAF 是 content:// 串（会被能力位挡掉），后者只是展示用的来源字符串。
  String _audioPathOf(Track track) => track.handle.pathish;

  @override
  void dispose() {
    // 作废在途结果，避免 dispose 之后还调 notifyListeners。
    _bumpGeneration();
    super.dispose();
  }
}
