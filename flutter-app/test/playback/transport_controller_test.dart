// test/playback/transport_controller_test.dart
//
// 播放编排：对译 src/state/player.tsx 的「播放编排 + 播放器事件」两段。
// 所有延时都走注入的假时钟（`FakeClock`），测试里不用真实 Timer。
import 'package:flutter_test/flutter_test.dart';
import 'package:light_music/playback/audio_driver.dart';
import 'package:light_music/playback/audio_player.dart';
import 'package:light_music/playback/play_error.dart';
import 'package:light_music/playback/play_mode.dart';
import 'package:light_music/playback/playlist.dart';
import 'package:light_music/playback/track.dart';
import 'package:light_music/playback/transport_controller.dart';

Track t(String id) =>
    Track(id: id, src: '/$id.flac', title: '歌$id', duration: 100);

/// 广播流是异步投递：等两轮事件循环，让「驱动事件 -> AudioPlayer -> 控制器」跑完。
Future<void> settle() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

class RecordingRecent implements RecentRecorder {
  final List<String> ids = [];
  final List<DateTime?> ats = [];

  @override
  void record(Track track, {DateTime? at}) {
    ids.add(track.id);
    ats.add(at);
  }
}

class RecordingToasts implements ToastSink {
  final List<String> messages = [];

  /// 经 [error] 发出的那几条（第 3 轮 I2 要断言「放弃」那句是**错误级**）。
  /// 加记一路，不动 [messages]，既有用例的断言一字未改。
  final List<String> errors = [];

  @override
  void show(String message, {String key = '', int durationMs = 3200}) =>
      messages.add(key.isEmpty ? message : '$message[$key]');

  @override
  void info(String message) => show(message);

  @override
  void error(String message, {int durationMs = 3200}) {
    errors.add(message);
    show(message);
  }
}

class _Scheduled {
  _Scheduled(this.callback);
  final void Function() callback;
}

/// 可手动推进的假时钟：实现 [DelayScheduler]，返回真能取消的句柄。
class FakeClock {
  final List<_Scheduled> _tasks = [];
  final List<int> scheduledMs = [];

  int get pendingCount => _tasks.length;

  CancelDelay schedule(Duration delay, void Function() callback) {
    scheduledMs.add(delay.inMilliseconds);
    final task = _Scheduled(callback);
    _tasks.add(task);
    return () => _tasks.remove(task);
  }

  /// 跑一批已排任务（新增的任务留到下一次 flush，便于断言「还会不会再排」）。
  void flush() {
    final batch = List<_Scheduled>.of(_tasks);
    _tasks.clear();
    for (final task in batch) {
      task.callback();
    }
  }
}

TransportController build({
  required Playlist playlist,
  required FakeAudioDriver driver,
  RecentRecorder? recent,
  RecordingToasts? toasts,
  int Function()? now,
}) => TransportController(
  player: AudioPlayer(driver, scheduler: (delay, callback) => callback()),
  recent: recent ?? RecordingRecent(),
  toasts: toasts ?? RecordingToasts(),
  playlist: playlist,
  now: now,
);

/// brief 约定的构造方式：控制器自带可注入时钟。
TransportController buildWithClock({
  required Playlist playlist,
  required FakeAudioDriver driver,
  required FakeClock clock,
  RecentRecorder? recent,
  RecordingToasts? toasts,
}) => TransportController(
  player: AudioPlayer(driver, scheduler: (delay, callback) => callback()),
  recent: recent ?? RecordingRecent(),
  toasts: toasts ?? RecordingToasts(),
  playlist: playlist,
  scheduler: clock.schedule,
);

void main() {
  group('模式与选曲', () {
    test('播第 0 首：driver 收到 open 与 play，最近播放记下', () async {
      final driver = FakeAudioDriver();
      final recent = RecordingRecent();
      final toasts = RecordingToasts();
      final c = build(
        playlist: Playlist.fromTracks([t('1'), t('2')]),
        driver: driver,
        recent: recent,
        toasts: toasts,
      );

      await c.playTrack('1');
      await settle();

      expect(driver.calls, ['open:/1.flac', 'volume:1.00', 'play']);
      expect(c.current!.id, '1');
      expect(c.view.value.current!.id, '1');
      expect(c.playing, isTrue);
      // 没出声（没有 position>0 的 timeupdate）之前不许记最近播放
      expect(recent.ids, isEmpty);
      expect(toasts.messages, isEmpty);
    });

    test('未知 id：不碰驱动、不弹提示、不动当前曲目', () async {
      final driver = FakeAudioDriver();
      final toasts = RecordingToasts();
      final c = build(
        playlist: Playlist.fromTracks([t('1')]),
        driver: driver,
        toasts: toasts,
      );

      await c.playTrack('nope');
      await settle();

      expect(driver.calls, isEmpty);
      expect(toasts.messages, isEmpty);
      expect(c.current!.id, '1');
    });

    test('模式循环顺序与标签同步给 view', () async {
      final toasts = RecordingToasts();
      final c = build(
        playlist: Playlist.fromTracks([t('1')]),
        driver: FakeAudioDriver(),
        toasts: toasts,
      );

      expect(c.view.value.mode, PlayMode.list);
      expect(c.cycleMode(), PlayMode.one);
      expect(c.view.value.mode, PlayMode.one);
      expect(playModeLabel(c.cycleMode()), '随机播放');
      expect(c.view.value.mode, PlayMode.shuffle);
      // 模式切换会原地改文案，不叠新条（原版 key = 'play-mode'）
      expect(toasts.messages.last, '播放模式：随机播放[play-mode]');
    });

    test('单曲循环下自动下一首是原地重播', () async {
      final driver = FakeAudioDriver();
      final c = build(
        playlist: Playlist.fromTracks(
          [t('1'), t('2')],
          mode: PlayMode.one,
          currentIndex: 0,
        ),
        driver: driver,
      );

      await c.playTrack('1');
      await settle();
      driver.calls.clear();

      await c.next(auto: true);
      await settle();

      expect(c.current!.id, '1');
      expect(driver.calls, contains('open:/1.flac'));
    });

    test('曲目播完自动开到下一首（列表模式）', () async {
      final driver = FakeAudioDriver();
      final c = build(
        playlist: Playlist.fromTracks([t('1'), t('2')]),
        driver: driver,
      );

      await c.playTrack('1');
      await settle();
      driver.calls.clear();

      // 原版 `ended` -> playNext({auto: true})（player.tsx:441）
      driver.emitCompleted();
      await settle();

      expect(c.current!.id, '2');
      expect(c.view.value.current!.id, '2');
      expect(driver.calls, contains('open:/2.flac'));
    });

    test('曲目播完在单曲循环下原地重播，不前进', () async {
      final driver = FakeAudioDriver();
      final c = build(
        playlist: Playlist.fromTracks(
          [t('1'), t('2')],
          mode: PlayMode.one,
          currentIndex: 0,
        ),
        driver: driver,
      );

      await c.playTrack('1');
      await settle();
      driver.calls.clear();

      driver.emitCompleted();
      await settle();

      // next(auto: true) 在单曲循环下返回当前索引：重开同一首，而不是第 2 首
      expect(c.current!.id, '1');
      expect(driver.calls.where((call) => call.startsWith('open:')).toList(), [
        'open:/1.flac',
      ]);
    });
  });

  // 2026-11-23：用户报「有的时候按上一曲、下一曲切歌时，没有正常切其他歌曲，
  // 而又是从头开始播放」。两条根因分别钉在两层：
  //   ① 「上一首」的 3 秒规则（播过 3 秒就回本曲开头而不是换歌）—— 本文件；
  //   ② 换源瞬间上一首的 completed 电平残留（media_kit 的 `completed` 是 mpv
  //      `eof-reached` 的影子，open 不复位），会把刚切到的那首再跳一次 ——
  //      驱动层 `MediaKitDriver.isSettledCompletion`，见
  //      test/playback/media_kit_driver_filter_test.dart。
  group('上一首 = 换歌', () {
    test('播过 10 秒再按上一首，照样切上一首（不再 seek 回 0）', () async {
      final driver = FakeAudioDriver();
      final c = build(
        playlist: Playlist.fromTracks([
          t('1'),
          t('2'),
          t('3'),
        ], currentIndex: 1),
        driver: driver,
      );

      await c.playTrack('2');
      await settle();

      driver.emitPosition(10);
      await settle();
      await c.previous();
      await settle();

      expect(c.current!.id, '1');
      expect(driver.calls, isNot(contains('seek:0.0')));
      expect(c.view.value.current!.id, '1');
    });

    test('刚好 3 秒、1 秒都是切上一首（没有阈值分支）', () async {
      final driver = FakeAudioDriver();
      final c = build(
        playlist: Playlist.fromTracks([t('1'), t('2')], currentIndex: 1),
        driver: driver,
      );

      await c.playTrack('2');
      await settle();
      driver.emitPosition(3);
      await settle();

      await c.previous();
      await settle();
      expect(c.current!.id, '1');
    });

    test('上一首在列表首项回绕到末项（与下一首对称）', () async {
      final driver = FakeAudioDriver();
      final c = build(
        playlist: Playlist.fromTracks([t('1'), t('2'), t('3')], currentIndex: 0),
        driver: driver,
      );

      await c.playTrack('1');
      await settle();
      await c.previous();
      await settle();

      expect(c.current!.id, '3');
    });
  });

  group('损坏曲目', () {
    test('打角标、1400ms 后自动跳下一首', () async {
      final clock = FakeClock();
      final driver = FakeAudioDriver()..failNext(kind: PlayErrorKind.decode);
      final toasts = RecordingToasts();
      final c = buildWithClock(
        playlist: Playlist.fromTracks([t('1'), t('2')]),
        driver: driver,
        clock: clock,
        toasts: toasts,
      );

      await c.playTrack('1');
      await settle();

      expect(c.playlist.byId('1')!.broken, isTrue);
      expect(c.consecutiveFailures, 1);
      expect(clock.scheduledMs, [1400]);
      expect(clock.pendingCount, 1);
      // 提示要带曲名：曲名用「」括住，别和错误文案混成一句（如「（對不起）」）
      expect(toasts.messages, [
        '「歌1」${errorMessageFor(PlayErrorKind.decode)}[broken-1]',
      ]);

      clock.flush();
      await settle();

      expect(c.current!.id, '2');
      expect(c.view.value.current!.id, '2');
      // 第二首正常可播：canplay 是唯一的清零时机
      expect(c.consecutiveFailures, 0);
    });

    test('未知错误的曲名用「」包住，不拼成「（對不起）」那种道歉句', () async {
      final clock = FakeClock();
      final driver = FakeAudioDriver()..failNext(kind: PlayErrorKind.unknown);
      final toasts = RecordingToasts();
      final c = buildWithClock(
        playlist: Playlist.fromTracks([
          Track(id: '1', src: '/sorry.mp3', title: '對不起', duration: 238),
          t('2'),
        ]),
        driver: driver,
        clock: clock,
        toasts: toasts,
      );

      await c.playTrack('1');
      await settle();

      expect(toasts.messages, ['「對不起」音频播放失败[broken-1]']);
    });

    test('canplay 摘掉非致命错误误打的角标（歌能播就不是坏档）', () async {
      final clock = FakeClock();
      final driver = FakeAudioDriver();
      final c = buildWithClock(
        playlist: Playlist.fromTracks([t('1'), t('2')]),
        driver: driver,
        clock: clock,
      );
      final published = <TransportView>[];
      c.view.addListener(() => published.add(c.view.value));

      await c.playTrack('1');
      await settle();
      final track = c.playlist.byId('1')!;
      expect(track.broken, isFalse);

      // 外挂 .lrc 一类的非致命错误先被当成失败：角标打上、排了自动跳
      driver.emitError(
        const DriverError(PlayErrorKind.unknown, 'Can not open external file'),
      );
      await settle();
      expect(track.broken, isTrue);
      expect(clock.pendingCount, 1);

      // 界面确实拿到过带角标的那一帧
      c.syncView();
      expect(c.view.value.current!.broken, isTrue);

      // 同一首照样 canplay：角标必须摘掉，待跳也要撤销
      driver.emitCanplay();
      await settle();
      expect(track.broken, isFalse);
      expect(c.view.value.current!.broken, isFalse);
      expect(clock.pendingCount, 0);
      expect(c.consecutiveFailures, 0);
      expect(published.last.current!.broken, isFalse);
    });

    test('连续出错只留一个待跳定时器（后一次取消前一次）', () async {
      final clock = FakeClock();
      final driver = FakeAudioDriver()..alwaysFail = true;
      final c = buildWithClock(
        playlist: Playlist.fromTracks([t('1'), t('2'), t('3')]),
        driver: driver,
        clock: clock,
      );

      await c.playTrack('1');
      await settle();
      expect(clock.pendingCount, 1);

      // 还没跳就再报一次错：必须把上一个定时器取消掉，不能排两条
      await c.playTrack('1');
      await settle();
      expect(clock.pendingCount, 1);
      expect(clock.scheduledMs, [1400, 1400]);
      expect(c.consecutiveFailures, 2);
    });

    test('手动切歌会取消待跳定时器', () async {
      final clock = FakeClock();
      final driver = FakeAudioDriver()..failNext();
      final c = buildWithClock(
        playlist: Playlist.fromTracks([t('1'), t('2')]),
        driver: driver,
        clock: clock,
      );

      await c.playTrack('1');
      await settle();
      expect(clock.pendingCount, 1);

      await c.playTrack('2');
      await settle();

      expect(clock.pendingCount, 0);
      expect(c.current!.id, '2');
    });
  });

  group('熔断', () {
    test('连续失败达到列表长度即停手：暂停、常驻提示、不再排定时器', () async {
      final clock = FakeClock();
      final driver = FakeAudioDriver()..alwaysFail = true;
      final toasts = RecordingToasts();
      final c = buildWithClock(
        playlist: Playlist.fromTracks([t('1'), t('2')]),
        driver: driver,
        clock: clock,
        toasts: toasts,
      );

      await c.playTrack('1');
      await settle();
      expect(c.consecutiveFailures, 1);

      clock.flush();
      await settle();

      expect(c.circuitOpen, isTrue);
      expect(c.view.value.circuitOpen, isTrue);
      expect(c.consecutiveFailures, 2);
      expect(driver.calls, contains('pause'));
      expect(clock.pendingCount, 0);
      // 只排过一次自动跳（第 2 首失败后就熔断了）
      expect(clock.scheduledMs, [1400]);
      expect(toasts.messages.any((m) => m.contains('已停止自动跳转')), isTrue);

      // 熔断后用户再点：照旧打角标，但绝不再排自动跳
      await c.playTrack('1');
      await settle();
      expect(c.circuitOpen, isTrue);
      expect(clock.pendingCount, 0);
      expect(clock.scheduledMs.length, 1);
    });

    test('失败计数只在 canplay 清零，位置/播放态不能洗掉它', () async {
      final clock = FakeClock();
      final driver = FakeAudioDriver()..alwaysFail = true;
      final c = buildWithClock(
        playlist: Playlist.fromTracks([t('1'), t('2')]),
        driver: driver,
        clock: clock,
      );

      await c.playTrack('1');
      await settle();
      expect(c.consecutiveFailures, 1);

      // 坏文件先出了一点声：timeupdate + playing 都不许清零
      driver.emitPosition(5);
      driver.emitPlaying(true);
      await settle();
      expect(c.consecutiveFailures, 1);

      // 真能播了（canplay）才清零
      driver.alwaysFail = false;
      await c.playTrack('1');
      await settle();
      expect(c.consecutiveFailures, 0);
      // 恢复可播后熔断也解开
      expect(c.circuitOpen, isFalse);
    });

    test('熔断后曲目播完不再自动续播', () async {
      final clock = FakeClock();
      final driver = FakeAudioDriver()..alwaysFail = true;
      final c = buildWithClock(
        playlist: Playlist.fromTracks([t('1'), t('2')]),
        driver: driver,
        clock: clock,
      );

      await c.playTrack('1');
      await settle();
      clock.flush();
      await settle();
      expect(c.circuitOpen, isTrue);
      driver.calls.clear();

      driver.emitCompleted();
      await settle();

      expect(c.circuitOpen, isTrue);
      expect(driver.calls.where((call) => call.startsWith('open:')), isEmpty);
    });
  });

  group('最近播放', () {
    test('真正出声才记；同一首 500ms 内重复不记；过窗再记一次', () async {
      var tick = 0;
      final driver = FakeAudioDriver();
      final recent = RecordingRecent();
      final c = build(
        playlist: Playlist.fromTracks([t('1'), t('2')]),
        driver: driver,
        recent: recent,
        now: () => tick,
      );

      await c.playTrack('1');
      await settle();
      // 只有 0 位置的 timeupdate（还有别的初始化事件）不记
      expect(recent.ids, isEmpty);

      tick = 600;
      driver.emitPosition(2);
      await settle();
      expect(recent.ids, ['1']);

      await c.playTrack('1');
      await settle();
      tick = 700;
      driver.emitPosition(3);
      await settle();
      expect(recent.ids.length, 1);

      tick = 2000;
      await c.playTrack('1');
      await settle();
      driver.emitPosition(4);
      await settle();
      expect(recent.ids, ['1', '1']);
    });

    test('记的是当前曲目 id，时间戳按注入的时钟走', () async {
      var tick = 0;
      final driver = FakeAudioDriver();
      final recent = RecordingRecent();
      final c = build(
        playlist: Playlist.fromTracks([t('1'), t('2')]),
        driver: driver,
        recent: recent,
        now: () => tick,
      );

      await c.playTrack('2');
      await settle();
      tick = 1234;
      driver.emitPosition(1);
      await settle();

      expect(recent.ids, ['2']);
      expect(recent.ats.single, DateTime.fromMillisecondsSinceEpoch(1234));
    });

    test('位置推进不触发 view 通知（进度走独立 notifier）', () async {
      final driver = FakeAudioDriver();
      final c = build(playlist: Playlist.fromTracks([t('1')]), driver: driver);

      await c.playTrack('1');
      await settle();

      var notices = 0;
      c.view.addListener(() => notices += 1);
      for (var i = 1; i <= 5; i++) {
        driver.emitPosition(i.toDouble());
      }
      await settle();

      expect(c.position.value, 5);
      expect(notices, 0);
    });

    test('buffered / duration 同步到独立 notifier', () async {
      final driver = FakeAudioDriver();
      final c = build(playlist: Playlist.fromTracks([t('1')]), driver: driver);

      await c.playTrack('1');
      await settle();
      expect(c.duration.value, 100);

      driver.emitBuffered(42);
      driver.emitPosition(7);
      await settle();
      expect(c.position.value, 7);
      // progress 的 bufferedEnd 要真的落到 notifier 上，不能停在换曲时的 0
      expect(c.buffered.value, 42);
      expect(c.duration.value, 100);
    });
  });

  group('被拦的自动播放', () {
    test('blocked 状态暴露给界面并可重试，重试最多 3 次', () async {
      final driver = FakeAudioDriver()
        ..playThrows = StateError('NotAllowedError: play blocked');
      final toasts = RecordingToasts();
      final c = build(
        playlist: Playlist.fromTracks([t('1')]),
        driver: driver,
        toasts: toasts,
      );

      await c.playTrack('1', autoplay: true);
      await settle();

      expect(c.blockedMessage, kAutoplayBlockedMessage);
      expect(c.view.value.blocked, kAutoplayBlockedMessage);
      expect(toasts.messages, [kAutoplayBlockedMessage]);

      for (var i = 0; i < 5; i++) {
        await c.userGesture();
        await settle();
      }

      // 首次 + 最多 3 次重试
      expect(driver.calls.where((call) => call == 'play').length, 1 + 3);
      // 第 3 轮 I2 改写的一句：从前这里期望「额度用完了提示还挂着」，而挂着的那条
      // 横幅带一颗「继续播放」按钮，按钮再点已经什么都不做了 —— 等于一个永远不动的
      // 死键。原版在同一位置（`src/state/player.tsx:204-208`）撤提示 + 报错，
      // 这里跟着改成「撤横幅」，重试额度的上限（上面那句 1 + 3）一字未动。
      expect(c.blockedMessage, isNull);
    });

    // 第 3 轮 I2：额度用尽那条路从前只有一句 `return`，静默。
    test('重试额度用尽后横幅撤下并明确提示点播放按钮', () async {
      final driver = FakeAudioDriver()
        ..playThrows = StateError('NotAllowedError: play blocked');
      final toasts = RecordingToasts();
      final c = build(
        playlist: Playlist.fromTracks([t('1')]),
        driver: driver,
        toasts: toasts,
      );

      await c.playTrack('1', autoplay: true);
      await settle();
      expect(c.blockedMessage, kAutoplayBlockedMessage);

      // 3 次额度 + 第 4 次（用尽那一次，不再碰内核）
      for (var i = 0; i < 4; i++) {
        await c.userGesture();
        await settle();
      }

      expect(
        c.blockedMessage,
        isNull,
        reason: '还要留着横幅就是留一个点不动的死按钮（原版 hideNotice()）',
      );
      expect(c.view.value.blocked, isNull, reason: '界面读的是视图快照，一并撤掉');
      expect(
        toasts.errors,
        contains('仍无法自动恢复播放，请点击播放按钮'),
        reason: '原版 player.tsx:206 是 error 级，这句文案逐字照搬',
      );

      // 第 5 次手势：已经放弃自动恢复，一次内核都不许再碰。
      driver.calls.clear();
      await c.userGesture();
      await settle();
      expect(driver.calls, isEmpty);
      expect(
        toasts.errors.where((message) => message == '仍无法自动恢复播放，请点击播放按钮'),
        hasLength(1),
        reason: '放弃只该说一句，之后每次点击再喊就成了刷屏',
      );
    });

    // 终审 I5：手势入口从「只有继续播放按钮」扩成「被拦状态下任何一次真实交互」，
    // 于是这条重试路径会被按钮自己的播放碰上一次。原版 `resumeAutoplay` 调的是
    // `player.play()`（原地续播），不是重载 —— 重载会把进度清零、还会跟播放
    // 按钮互相打断（现象：点一下播放，歌从 0:00 重新开始）。
    test('手势重试是原地续播，不重载也不丢进度（I5）', () async {
      final driver = FakeAudioDriver()
        ..playThrows = StateError('NotAllowedError: play blocked');
      final c = build(
        playlist: Playlist.fromTracks([t('1'), t('2')]),
        driver: driver,
      );

      await c.playTrack('1', autoplay: true);
      await settle();
      expect(c.blockedMessage, kAutoplayBlockedMessage);

      driver.emitPosition(48);
      await settle();
      driver.calls.clear();

      await c.userGesture();
      await settle();

      expect(
        driver.calls.where((call) => call.startsWith('open:')),
        isEmpty,
        reason: '内核里就是这一首，重试不该重新换源',
      );
      expect(driver.calls, contains('play'));
      expect(c.position.value, 48, reason: '重试之后进度仍停在原处');
    });

    test('没有被拦时 userGesture 不动播放器', () async {
      final driver = FakeAudioDriver();
      final c = build(playlist: Playlist.fromTracks([t('1')]), driver: driver);

      await c.playTrack('1');
      await settle();
      driver.calls.clear();

      await c.userGesture();
      await settle();

      expect(driver.calls, isEmpty);
    });
  });

  group('播放控制透传', () {
    test('togglePlay 暂停后原位恢复，seek/volume 走驱动', () async {
      final driver = FakeAudioDriver();
      final c = build(playlist: Playlist.fromTracks([t('1')]), driver: driver);

      await c.playTrack('1');
      await settle();
      expect(c.view.value.playing, isTrue);

      await c.togglePlay();
      await settle();
      expect(c.view.value.playing, isFalse);

      driver.emitPosition(12);
      await settle();
      driver.calls.clear();

      await c.togglePlay();
      await settle();
      // 内核里就是这一首：续播不该整首重载，所以既不再 open 也不 seek 回去
      // （终审 I2 —— 旧写法 load+seek 会有一下静音/loading、进度先跳 0 再跳回来）
      expect(driver.calls, isNot(contains(startsWith('open:'))));
      expect(driver.calls, isNot(contains(startsWith('seek:'))));
      expect(driver.calls, contains('play'));
      expect(c.position.value, 12);

      await c.seekTo(30);
      expect(driver.calls.last, 'seek:30.0');
      expect(await c.seekBy(-5), isTrue);
      expect(driver.calls.last, 'seek:25.0');

      await c.setVolume(0.4);
      expect(driver.calls.last, 'volume:0.40');
      expect(c.view.value.volume, 0.4);

      await c.toggleMute();
      expect(c.view.value.muted, isTrue);
    });

    test('暂停再点是重放同一条 resume：load 次数不增加、位置不变（I2）', () async {
      final driver = FakeAudioDriver();
      final c = build(
        playlist: Playlist.fromTracks([t('1'), t('2')]),
        driver: driver,
      );

      await c.playTrack('1');
      await settle();
      driver.emitPosition(30);
      await settle();

      await c.togglePlay(); // 暂停
      await settle();
      driver.calls.clear(); // 只留「再按一次播放」这一步

      await c.togglePlay(); // 播放
      await settle();

      expect(
        driver.calls.where((call) => call.startsWith('open:')),
        isEmpty,
        reason: '已加载同一首时界面按钮不该走整首重载',
      );
      expect(driver.calls, contains('play'));
      expect(c.position.value, 30, reason: '进度纹丝不动，与原版 audio.play() 一致');
      expect(c.view.value.playing, isTrue);
    });

    test('内核里没有这一首时 togglePlay 才加载', () async {
      final driver = FakeAudioDriver();
      final c = build(
        playlist: Playlist.fromTracks([t('1'), t('2')]),
        driver: driver,
      );

      // 只把播放列表的指针挪到 2，内核里还什么都没加载
      c.playlist.setCurrentById('2');
      expect(c.player.track, isNull);

      await c.togglePlay();
      await settle();

      expect(driver.calls, contains('open:/2.flac'));
      expect(c.view.value.playing, isTrue);
    });

    test('空列表时 togglePlay 只提示，不碰驱动', () async {
      final driver = FakeAudioDriver();
      final toasts = RecordingToasts();
      final c = TransportController(
        player: AudioPlayer(driver),
        recent: RecordingRecent(),
        toasts: toasts,
        scheduler: (delay, callback) => () {},
      );

      await c.togglePlay();
      await settle();

      expect(driver.calls, isEmpty);
      expect(toasts.messages.single, contains('播放列表为空'));
    });
  });

  group('视图身份（终审 minor 2）', () {
    /// 缺陷复现（改前红）：`TransportView.operator==` 只比 `current?.id`，
    /// 于是 C1 那条「后台回填原地改活对象」的路径改完标题 / 封面 / 时长之后，
    /// publish 出来的新视图与旧视图相等，`ValueNotifier` 直接不通知 ——
    /// 界面（和任何按 TransportView 判等的订阅者）永远停在只有文件名的那一帧。
    test('同一首歌回填后封面 / 标题变化，视图身份要跟着变并通知订阅者', () async {
      final driver = FakeAudioDriver();
      final track = t('1'); // 导入瞬间只有文件名拆出来的标题，没封面没时长
      final c = build(playlist: Playlist.fromTracks([track]), driver: driver);
      await c.playTrack('1');
      await settle();

      var notifications = 0;
      c.view.addListener(() => notifications++);
      final before = c.view.value;

      // 后台回填：改的就是列表里那个活对象（C1 走这条路）
      track
        ..title = '岁月如歌'
        ..artist = '陈奕迅'
        ..album = '七'
        ..cover = 'C:/covers/1.jpg'
        ..duration = 213;
      c.syncView();

      expect(notifications, 1, reason: '展示字段变了却不通知，界面就停在旧标签上（与 C1 叠加最明显）');
      final after = c.view.value;
      expect(after.current!.title, '岁月如歌');
      expect(after, isNot(before), reason: '两份视图必须判为不相等');
      expect(after.hashCode, isNot(before.hashCode));

      // 再 publish 一次同样的内容：不许当成变化（否则每帧都重建整棵界面）
      c.syncView();
      expect(notifications, 1);
    });

    test('被标损坏的同 id 曲目同样算身份变化', () {
      final track = t('1');
      final before = TransportView(current: track);
      track.broken = true;
      expect(TransportView(current: track), isNot(before));
    });

    test('时长未知（NaN）不许参与「永远不相等」：同字段两份视图仍旧相等', () {
      // NaN != NaN 是浮点语义；直接把 duration 原值塞进相等判断，每次 publish
      // 都会被判成「变了」，于是进度条每秒重建整棵界面。未知时长归一成 null。
      final a = Track(id: '1', src: '/1.flac', title: '歌1');
      final b = Track(id: '1', src: '/1.flac', title: '歌1');
      expect(a.duration.isNaN, isTrue);
      expect(TransportView(current: a), TransportView(current: b));
      expect(
        TransportView(current: a).hashCode,
        TransportView(current: b).hashCode,
      );
      expect(TransportView(), TransportView(current: null));

      // 补上时长之后与「没时长」必须算变化（回填的就是这一格）
      a.duration = 100;
      expect(TransportView(current: a), isNot(TransportView(current: b)));
    });
  });

  group('时长未知的曲目播起来之后补上（2026-11-30 用户报「有的时候时间显示不出来」）', () {
    test('内核报出真实时长 → 曲目补上 + 视图变化 + 只通知一次', () async {
      final driver = FakeAudioDriver();
      // 时长未知（探针 3 秒预算没赶上那一支）：列表里显示 --:--
      final unknown = Track(id: 'u', src: '/u.flac', title: '歌u');
      expect(unknown.hasDuration, isFalse);
      final playlist = Playlist.fromTracks([unknown]);
      final c = build(playlist: playlist, driver: driver);
      final learned = <String>[];
      c.onDurationLearned = (track) => learned.add(track.id);

      await c.playTrack('u');
      await settle();

      // 打开成功时内核就报了时长（假驱动对未知时长给 100）
      expect(unknown.hasDuration, isTrue);
      expect(unknown.duration, 100);
      expect(c.view.value.current!.duration, 100);
      expect(learned, ['u'], reason: '落库 / 重绘只该被喊一次');

      // 之后每秒的 timeupdate 不许再喊：已经有时长的那首直接返回
      driver.emitPosition(3);
      await settle();
      driver.emitDuration(100);
      await settle();
      expect(learned, ['u']);
      expect(unknown.duration, 100);

      await c.dispose();
    });

    test('曲目本来就有时长：内核报别的值也不覆盖', () async {
      final driver = FakeAudioDriver();
      final known = t('k'); // duration = 100
      final c = build(playlist: Playlist.fromTracks([known]), driver: driver);
      final learned = <String>[];
      c.onDurationLearned = (track) => learned.add(track.id);
      known.duration = 123; // 故意与内核不一致

      await c.playTrack('k');
      await settle();
      expect(known.duration, 123);
      expect(learned, isEmpty);

      await c.dispose();
    });
  });

  group('生命周期', () {
    test('dispose 取消待跳定时器并停掉播放器', () async {
      final clock = FakeClock();
      final driver = FakeAudioDriver()..failNext();
      final c = buildWithClock(
        playlist: Playlist.fromTracks([t('1'), t('2')]),
        driver: driver,
        clock: clock,
      );

      await c.playTrack('1');
      await settle();
      expect(clock.pendingCount, 1);

      await c.dispose();

      expect(clock.pendingCount, 0);
      expect(driver.calls, contains('dispose'));
    });
  });
}
