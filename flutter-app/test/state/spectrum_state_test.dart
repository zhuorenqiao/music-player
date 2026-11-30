// test/state/spectrum_state_test.dart
//
// D.3 实时频谱调度层的状态机。用可控的假源，不解码、不碰平台通道。
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:light_music/playback/track.dart';
import 'package:light_music/playback/track_handle.dart';
import 'package:light_music/state/spectrum_state.dart';
import 'package:light_music/wave/spectrum_pipeline.dart';

/// 最小合法帧表（1 帧 × 64 band + 128 wave）。
SpectrumFrameTable _table() => SpectrumFrameTable(
      sampleRate: 44100,
      frameMs: 50,
      frameCount: 1,
      bands: Uint8List(64)..fillRange(0, 64, 100),
      wave: Int8List(128),
    );

Track _track(String id, {TrackHandle? handle, double duration = 100}) => Track(
      id: id,
      src: '/music/$id.flac',
      title: id,
      handle: handle ?? FilePathHandle('/music/$id.flac'),
      duration: duration,
    );

/// 窗口表：整张表的值都是 [value]，起点 [startMs]、[frames] 帧（50ms/帧）。
SpectrumFrameTable _window(int startMs, int frames, {int value = 100}) {
  return SpectrumFrameTable(
    sampleRate: 44100,
    frameMs: 50,
    frameCount: frames,
    bands: Uint8List(frames * 64)..fillRange(0, frames * 64, value),
    wave: Int8List(frames * 128),
    startMs: startMs,
  );
}

/// 异步可控的假源：`cached` / `request` 的结果由测试用 Completer 给。
class _FakeSource implements SpectrumSource {
  final List<String> cachedCalls = <String>[];
  final List<String> requestCalls = <String>[];
  final List<Completer<SpectrumFrameTable?>> pending = [];
  SpectrumFrameTable? cachedResult;

  @override
  Future<SpectrumFrameTable?> cached(String trackKey, String audioPath) async {
    cachedCalls.add(trackKey);
    return cachedResult;
  }

  @override
  Future<SpectrumFrameTable?> request(
    String trackKey,
    String audioPath, {
    bool prioritize = false,
  }) {
    requestCalls.add(trackKey);
    final c = Completer<SpectrumFrameTable?>();
    pending.add(c);
    return c.future;
  }

  void complete(int index, SpectrumFrameTable? table) =>
      pending[index].complete(table);
}

/// 把异步链路的空转跑完（不排真 Timer）。
Future<void> _flush() async {
  for (var i = 0; i < 6; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

/// 异步可控的「分段源」假实现：记录每次窗口请求，用 Completer 交结果。
class _FakeWindowSource implements SpectrumWindowSource {
  final List<String> cachedCalls = <String>[];
  final List<List<int>> windows = <List<int>>[];
  final List<Completer<SpectrumFrameTable?>> pending =
      <Completer<SpectrumFrameTable?>>[];
  final List<String> fullRequests = <String>[];
  final List<Completer<SpectrumFrameTable?>> fullPending =
      <Completer<SpectrumFrameTable?>>[];
  SpectrumFrameTable? cachedResult;

  @override
  Future<SpectrumFrameTable?> cached(String trackKey, String audioPath) async {
    cachedCalls.add(trackKey);
    return cachedResult;
  }

  @override
  Future<SpectrumFrameTable?> request(
    String trackKey,
    String audioPath, {
    bool prioritize = false,
  }) {
    fullRequests.add(trackKey);
    final c = Completer<SpectrumFrameTable?>();
    fullPending.add(c);
    return c.future;
  }

  @override
  Future<SpectrumFrameTable?> requestWindow(
    String trackKey,
    String audioPath, {
    required int startMs,
    required int endMs,
    bool prioritize = false,
  }) {
    windows.add([startMs, endMs, prioritize ? 1 : 0]);
    final c = Completer<SpectrumFrameTable?>();
    pending.add(c);
    return c.future;
  }

  void complete(int index, SpectrumFrameTable? table) =>
      pending[index].complete(table);
}

void main() {
  group('懒启动', () {
    test('歌词页没打开：完全不碰解析源', () async {
      final src = _FakeSource();
      final state = SpectrumState(source: src);
      addTearDown(state.dispose);

      state.setCurrent(_track('a'));
      await _flush();

      expect(src.cachedCalls, isEmpty);
      expect(src.requestCalls, isEmpty);
      expect(state.frameTable, isNull);
      expect(state.isLoading, isFalse);
    });

    test('打开歌词页才启动；先读缓存，miss 才 request', () async {
      final src = _FakeSource();
      final state = SpectrumState(source: src);
      addTearDown(state.dispose);

      state.setCurrent(_track('a'));
      state.setVisible(true);
      await _flush();

      expect(src.cachedCalls, ['a']);
      expect(src.requestCalls, ['a']);
      expect(state.isLoading, isTrue);
    });

    test('缓存命中就不入队解码', () async {
      final src = _FakeSource()..cachedResult = _table();
      final state = SpectrumState(source: src);
      addTearDown(state.dispose);

      state.setCurrent(_track('a'));
      state.setVisible(true);
      await _flush();

      expect(src.cachedCalls, ['a']);
      expect(src.requestCalls, isEmpty);
      expect(state.frameTable, isNotNull);
      expect(state.frameTableFor('a'), same(state.frameTable));
      expect(state.frameTableFor('b'), isNull, reason: '换曲目不串表');
      expect(state.isFallback, isFalse);
    });
  });

  group('到货与降级', () {
    test('request 返回表 → 按曲目 id 可取，且通知一次', () async {
      final src = _FakeSource();
      final state = SpectrumState(source: src);
      addTearDown(state.dispose);
      var notifications = 0;
      state.addListener(() => notifications += 1);

      state.setCurrent(_track('a'));
      state.setVisible(true);
      await _flush();
      src.complete(0, _table());
      await _flush();

      expect(state.frameTableFor('a'), isNotNull);
      expect(state.isFallback, isFalse);
      expect(state.isLoading, isFalse);
      expect(notifications, 1);
    });

    test('request 返回 null → 显式降级，isFallback 为真', () async {
      final src = _FakeSource();
      final state = SpectrumState(source: src);
      addTearDown(state.dispose);

      state.setCurrent(_track('a'));
      state.setVisible(true);
      await _flush();
      src.complete(0, null);
      await _flush();

      expect(state.frameTable, isNull);
      expect(state.isFallback, isTrue);
    });

    test('SAF/content:// 句柄：跳过解析，不排队白等', () async {
      final src = _FakeSource();
      final state = SpectrumState(source: src);
      addTearDown(state.dispose);

      state.setCurrent(
        _track(
          'saf',
          handle: SafUriHandle('content://media/external/audio/42', 'a.flac'),
        ),
      );
      state.setVisible(true);
      await _flush();

      expect(src.cachedCalls, isEmpty);
      expect(src.requestCalls, isEmpty);
      expect(state.isFallback, isTrue);
    });
  });

  group('换曲作废在途结果', () {
    test('旧歌的解码结果回来时已换曲 → 不挂表', () async {
      final src = _FakeSource();
      final state = SpectrumState(source: src);
      addTearDown(state.dispose);

      state.setCurrent(_track('a'));
      state.setVisible(true);
      await _flush();

      state.setCurrent(_track('b'));
      await _flush();
      expect(src.requestCalls, ['a', 'b']);

      // 旧歌的结果后回来：必须被 generation 挡掉。
      src.complete(0, _table());
      await _flush();
      expect(state.frameTable, isNull, reason: '旧歌的表不能挂到当前状态上');

      // 新歌的结果回来才生效。
      src.complete(1, _table());
      await _flush();
      expect(state.frameTableFor('b'), isNotNull);
      expect(state.frameTableFor('a'), isNull);
    });

    test('关页作废在途结果，重新打开会再走一遍缓存', () async {
      final src = _FakeSource();
      final state = SpectrumState(source: src);
      addTearDown(state.dispose);

      state.setCurrent(_track('a'));
      state.setVisible(true);
      await _flush();
      state.setVisible(false);
      src.complete(0, _table());
      await _flush();
      expect(state.frameTable, isNull);

      state.setVisible(true);
      await _flush();
      expect(src.cachedCalls, ['a', 'a'], reason: '重新打开要重新判缓存');
    });

    test('换曲时立刻清掉已到货的表（不画上一首的频谱）', () async {
      final src = _FakeSource()..cachedResult = _table();
      final state = SpectrumState(source: src);
      addTearDown(state.dispose);

      state.setCurrent(_track('a'));
      state.setVisible(true);
      await _flush();
      expect(state.frameTableFor('a'), isNotNull);

      state.setCurrent(_track('b'));
      expect(state.frameTableFor('a'), isNull);
      expect(state.frameTable, isNull);
    });
  });

  group('去重', () {
    test('同一首歌的语义快照重复推送不重复入队', () async {
      final src = _FakeSource();
      final state = SpectrumState(source: src);
      addTearDown(state.dispose);

      state.setVisible(true);
      state.setCurrent(_track('a'));
      state.setCurrent(_track('a')); // 同一个 id / 同一份路径
      await _flush();

      expect(src.requestCalls, ['a']);
    });
  });

  group('分段渐进（首段先出真谱）', () {
    test('首段 0~8s 先挂表，后续 20s 一段补；isLoading 首段到货即结束', () async {
      final src = _FakeWindowSource();
      final state = SpectrumState(source: src);
      addTearDown(state.dispose);

      state.setCurrent(_track('a'));
      state.setVisible(true);
      await _flush();

      expect(src.cachedCalls, ['a']);
      expect(src.windows, [
        [0, 8000, 1],
      ], reason: '未命中缓存 → 先解开头 8 秒，且插队');
      expect(state.isLoading, isTrue);
      expect(state.frameTable, isNull, reason: '首段没回来前仍是装饰');

      src.complete(0, _window(0, 160)); // 8s
      await _flush();

      expect(state.frameTableFor('a'), isNotNull);
      expect(state.frameTable!.startMs, 0);
      expect(state.frameTable!.endMs, 8000);
      expect(state.isLoading, isFalse, reason: '已经能画真谱，不再算 loading');
      expect(state.isStreaming, isTrue, reason: '后台继续补后面的段');
      expect(src.windows[1], [8000, 28000, 1],
          reason: '首段之后补 20s，把覆盖拉到 28s');
    });

    test('两段窗口铺到 28s 后请求整轨补全，整表替换且收工', () async {
      final src = _FakeWindowSource();
      final state = SpectrumState(source: src);
      addTearDown(state.dispose);

      state.setCurrent(_track('a', duration: 200));
      state.setVisible(true);
      await _flush();
      src.complete(0, _window(0, 160));
      await _flush();
      src.complete(1, _window(8000, 400));
      await _flush();

      final table = state.frameTable!;
      expect(table.startMs, 0);
      expect(table.frameCount, 560, reason: '160 + 400，接缝无缺口');
      expect(table.endMs, 28000);
      expect(src.windows.length, 2, reason: '不再按 20s 一段解到曲尾');
      expect(src.fullRequests, ['a'], reason: '28s 之后整轨在后台补全');

      src.fullPending.single.complete(_window(0, 4000)); // 整轨 200s
      await _flush();

      expect(state.frameTable!.startMs, 0);
      expect(state.frameTable!.frameCount, 4000, reason: '整表替换窗口表');
      expect(state.isStreaming, isFalse);
      expect(state.isLoading, isFalse);
      expect(state.isFallback, isFalse);
    });

    test('seek 到远处：第二段直接跳过去，整轨补全后换回从 0 开始的整表', () async {
      final src = _FakeWindowSource();
      final state = SpectrumState(source: src);
      addTearDown(state.dispose);

      state.setCurrent(_track('a', duration: 300));
      state.setVisible(true);
      await _flush();
      state.notePosition(180); // 首段还在途，用户已经 seek 到 3 分钟

      src.complete(0, _window(0, 160));
      await _flush();

      expect(src.windows[1].sublist(0, 2), [179000, 199000],
          reason: '下一段从当前位置附近起解，而不是死板地解 8~28s');

      src.complete(1, _window(179000, 400));
      await _flush();

      final table = state.frameTable!;
      expect(table.startMs, 179000, reason: '与旧区间不相邻 → 整表换成新窗口');
      expect(table.frameCount, 400);
      expect(src.fullRequests, ['a']);

      src.fullPending.single.complete(_window(0, 6000));
      await _flush();
      expect(state.frameTable!.startMs, 0);
      expect(state.frameTable!.frameCount, 6000);
    });

    test('中途打开歌词页：首段从当前位置附近起解，不从 0 解', () async {
      final src = _FakeWindowSource();
      final state = SpectrumState(source: src);
      addTearDown(state.dispose);

      state.setCurrent(_track('a', duration: 300));
      state.notePosition(30);
      state.setVisible(true);
      await _flush();

      expect(src.windows.first.sublist(0, 2), [29000, 37000]);
      expect(state.isFallback, isFalse);
    });

    test('首段失败 → 退回整轨 request；整轨也失败才算显式降级', () async {
      final src = _FakeWindowSource();
      final state = SpectrumState(source: src);
      addTearDown(state.dispose);

      state.setCurrent(_track('a'));
      state.setVisible(true);
      await _flush();

      src.complete(0, null); // 分段解码失败
      await _flush();
      expect(src.fullRequests, ['a'], reason: '退回老路径，至少中后段还能真');

      src.fullPending[0].complete(_window(0, 200));
      await _flush();
      expect(state.frameTable!.frameCount, 200);
      expect(state.isFallback, isFalse);
      expect(state.isStreaming, isFalse);
    });

    test('缓存命中：不启动任何分段请求', () async {
      final src = _FakeWindowSource()..cachedResult = _window(0, 400);
      final state = SpectrumState(source: src);
      addTearDown(state.dispose);

      state.setCurrent(_track('a'));
      state.setVisible(true);
      await _flush();

      expect(state.frameTable!.frameCount, 400);
      expect(src.windows, isEmpty);
      expect(src.fullRequests, isEmpty);
      expect(state.isStreaming, isFalse);
    });

    test('换曲：旧歌的分段结果回来不挂表，新歌首段优先', () async {
      final src = _FakeWindowSource();
      final state = SpectrumState(source: src);
      addTearDown(state.dispose);

      state.setCurrent(_track('a'));
      state.setVisible(true);
      await _flush();
      expect(src.windows.first.sublist(0, 2), [0, 8000]);

      state.setCurrent(_track('b'));
      await _flush();
      expect(src.windows.length, 2);
      expect(src.windows[1].sublist(0, 2), [0, 8000]);
      expect(src.windows[1][2], 1, reason: '新歌首段插队');

      src.complete(0, _window(0, 160)); // 旧歌结果后到
      await _flush();
      expect(state.frameTable, isNull, reason: '旧表不能挂到新歌上');

      src.complete(1, _window(0, 160));
      await _flush();
      expect(state.frameTableFor('b'), isNotNull);
      expect(state.frameTableFor('a'), isNull);
    });
  });
}
