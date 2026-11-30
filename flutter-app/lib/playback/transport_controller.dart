// lib/playback/transport_controller.dart
//
// 播放编排：对译 src/state/player.tsx 的「播放编排」（254-347）与
// 「播放器事件」（403-479）两段。职责边界：
//   - 曲目切换的入口只有 [playTrack]，上下曲 / 自动跳 / 损坏跳 / 曲末续播都汇到它；
//   - 曲末自动续播：`CompletedEvent` -> `next(auto: true)`（player.tsx:441），熔断后停手；
//   - 上一首 = 换歌（与下一首对称；没有「回本曲开头」那套三秒规则，见 [previous]）；
//   - 加载失败 -> 打角标 + 1400ms 后自动跳，连续失败到列表长度就熔断；
//   - 失败计数只在 canplay 清零（player.tsx:412 的清零点），位置 / 播放态不许洗它；
//   - 真的出声（position > 0 的 timeupdate）才记最近播放，500ms 内同曲不重复。
//
// 延时任务全部走可注入的 [DelayScheduler]：测试注入假时钟，生产用真 Timer。
// 进度（position / buffered / duration）走独立 ValueNotifier —— timeupdate 每秒
// 好几次，绝不能触发 [view] 的通知（否则整个界面跟着每一帧重绘）。
import 'dart:async';
import 'dart:math' show max;

import 'package:flutter/foundation.dart';

import 'audio_player.dart';
import 'play_error.dart';
import 'play_mode.dart';
import 'playlist.dart';
import 'track.dart';

/// 最近播放记录接口。排序、去重、截断都归实现
/// （T16 用 `RecentStore` 实现，对齐 recent-store.js:69-99：
/// 同 id 复用旧条目并置顶，绝不产生重复项）。
abstract class RecentRecorder {
  /// 记一次播放。[at] 是这次播放的时间，缺省由实现取当前时间。
  void record(Track track, {DateTime? at});
}

/// 提示条接口（T20 用 `ToastState` 实现）。
///
/// [show] 的 [key] 相同即原地改文案并重新计时，不叠一条新的；
/// 需要「常驻」的事（被拦、全列表失败）用它，别用会自己消失的临时条。
abstract class ToastSink {
  void show(String message, {String key = '', int durationMs = 3200});
  void info(String message);

  /// 失败类提示。
  ///
  /// [durationMs] 是 T12 加的可选时长：手动 `.lrc` 链路的四处提示在原版里都传
  /// 6000（`src/state/library.tsx:76/85/101/106`），比默认的 3200 长一倍 ——
  /// 文件名配对失败时用户要读完一整句才知道是哪个文件没配上。
  /// 已有调用点一行都不用改（默认值保持 3200）。
  void error(String message, {int durationMs = 3200});
}

/// 取消一次已排的延时任务；幂等，重复调用无害。
typedef CancelDelay = void Function();

/// 延时调度入口。默认 `Timer`；测试注入可手动推进的假时钟。
typedef DelayScheduler = CancelDelay Function(
  Duration delay,
  void Function() callback,
);

/// 损坏曲目自动跳下一首前的等待（毫秒）。
const int kBrokenSkipDelayMs = 1400;

/// 被拦的自动播放最多重试几次（constants.ts MAX_AUTOPLAY_RETRIES）。
const int kMaxAutoplayRetries = 3;

/// 同一首曲子两次记账的最小间隔（recent-store.js NOOP_WINDOW）。
const int kRecentDedupeMs = 500;

/// 界面订阅的播放态快照。只在「语义变化」时重建并推给 [TransportController.view]。
class TransportView {
  TransportView({
    this.playing = false,
    this.loading = false,
    this.circuitOpen = false,
    this.blocked,
    this.current,
    this.mode = PlayMode.list,
    this.volume = kDefaultVolume,
    this.muted = false,
  }) : _display = _displayOf(current);

  final bool playing;
  final bool loading;
  final bool circuitOpen;

  /// 被拦的提示文案（非 null 即处于「等用户点一下」的状态）。
  final String? blocked;

  final Track? current;
  final PlayMode mode;
  final double volume;
  final bool muted;

  /// 建好这一刻的**展示快照**（终审 minor 2）。
  ///
  /// 为什么不是判等时现取 `[current]` 的字段：`current` 是播放列表里的那个
  /// **活对象**，回填（C1）就是原地改它 —— 事后读它的字段，两份视图永远读到
  /// 同一份「最新值」，相等判断就形同虚设（`ValueNotifier` 仍然不发通知）。
  /// 所以身份必须在构造时抄下来，抄成不可变的值。
  ///
  /// 从前这里只比 `current?.id`：同一首歌的 title / artist / cover / album /
  /// broken 被后台回填改掉之后两份视图仍然相等，靠 TransportView 判等的订阅者
  /// （舞台、控制条、媒体会话快照）就永远停在「只有文件名」那一帧。
  ///
  /// 时长抄的是**归一后的值**：`hasDuration` 为假时一律记 null。直接把
  /// `track.duration` 放进来会踩 `NaN != NaN` 的浮点语义，那样每次 publish
  /// 都算「变了」，整棵界面跟着 4Hz 的进度重建（正是本文件开头禁止的事）。
  final Object? _display;

  static Object? _displayOf(Track? track) => track == null
      ? null
      : (
          track.id,
          track.title,
          track.artist,
          track.album,
          track.cover,
          track.hasDuration ? track.duration : null,
          track.broken,
        );

  @override
  bool operator ==(Object other) =>
      other is TransportView &&
      other.playing == playing &&
      other.loading == loading &&
      other.circuitOpen == circuitOpen &&
      other.blocked == blocked &&
      other.mode == mode &&
      other.volume == volume &&
      other.muted == muted &&
      other._display == _display;

  @override
  int get hashCode => Object.hash(
    playing,
    loading,
    circuitOpen,
    blocked,
    _display,
    mode,
    volume,
    muted,
  );

  @override
  String toString() =>
      'TransportView(playing: $playing, loading: $loading, '
      'circuitOpen: $circuitOpen, blocked: $blocked, '
      'current: ${current?.id}, mode: ${mode.name})';
}

/// 播放编排：模式、上下曲、损坏与熔断，最近播放记账。
class TransportController {
  TransportController({
    required this.player,
    required this.recent,
    required this.toasts,
    Playlist? playlist,
    int Function()? now,
    DelayScheduler? scheduler,
  }) : playlist = playlist ?? Playlist(tracks: const []),
       _now = now ?? (() => DateTime.now().millisecondsSinceEpoch),
       _schedule = scheduler ?? _timerSchedule {
    _sub = player.events.listen(_onPlayerEvent);
    _syncProgressFrom(player);
    _publish();
  }

  final AudioPlayer player;
  final RecentRecorder recent;
  final ToastSink toasts;
  final Playlist playlist;
  final int Function() _now;
  final DelayScheduler _schedule;

  late final StreamSubscription<PlayerEvent> _sub;

  final ValueNotifier<double> _position = ValueNotifier<double>(0);
  final ValueNotifier<double?> _buffered = ValueNotifier<double?>(null);
  final ValueNotifier<double?> _duration = ValueNotifier<double?>(null);
  final ValueNotifier<TransportView> _view = ValueNotifier<TransportView>(
    TransportView(),
  );

  /// 播放器第一次报出真实时长时的回调（装配层接到 `LibraryState` 的落库 + 重绘）。
  ///
  /// 探针 3 秒预算没赶上（大文件首开、盘没挂稳、媒体线程排队）那一首会停在
  /// `--:--`；可解码器明明知道它有多长 —— 播起来的那一刻这一格就该补上。
  /// 每条曲目只会触发一次（[Track.hasDuration] 变真之后 [_adoptReportedDuration]
  /// 立刻返回），所以列表不会跟着 4Hz 的进度刷新。
  void Function(Track track)? onDurationLearned;

  int _consecutiveFailures = 0;
  bool _circuitOpen = false;
  bool _loading = false;
  bool _disposed = false;
  String? _blockedMessage;
  int _blockedRetries = 0;
  CancelDelay? _cancelSkip;
  String _lastRecentId = '';
  int _lastRecentAt = 0;

  /// 停止播放之后的收尾钩子（终审 R2，落盘时机见 R2 的残留那条）：装配层把它
  /// 接到 `PlayerState.flushPersist`，让「指针已被清空」这个事实**当场**落进 prefs。
  ///
  /// 为什么必须由 [stopPlayback] 自己喊这一声：它清掉的是**播放指针**，而指针
  /// 正是 prefs `currentId` 那一份现场的唯一真相；这条路径上原本没有任何东西
  /// 会落盘 —— [AudioPlayer.pause] / [AudioPlayer.stop] 从「已经暂停」走过去时
  /// 连一个驱动事件都不发（内核状态本来就没变），`PlayerState._onEvent` 因此
  /// 一次盘都排不上，prefs 里留下的还是停止前那个 currentId，重启就把用户明明
  /// 停掉的那首歌复活了。第 1 轮那条用例手调 `flushPersist()`，正好把这个缺口
  /// 绕了过去，所以它一直绿、真实链路一直是断的。
  ///
  /// 为什么签名是 `Future<void> Function()` 而且必须 `await`（第 2 轮 B 段补的
  /// 那半句）：接 `schedulePersist` 时落盘排在 400ms 防抖之后，于是「按了停止
  /// 马上杀进程」这一次停止等于没发生 —— 防抖窗口对**播放推进**是省写盘的
  /// 优化，对**停止**却是一段真实的丢数据窗口。改成异步可等待的同步语义后，
  /// `await stopPlayback()` 返回即代表现场已经落定。
  ///
  /// 可变字段而不是构造参数：组合根先建 `TransportController` 才建
  /// [PlayerState]，只能建好之后再接。
  Future<void> Function()? onStopped;

  /// 播放进度（秒）。每次 timeupdate 都变，只推这个，不碰 [view]。
  ValueNotifier<double> get position => _position;

  /// 已缓冲到的秒数；内核还没报过是 null。
  ValueNotifier<double?> get buffered => _buffered;

  /// 当前曲目总时长；未知时 null（对齐原版 `Number.NaN` 的「未知」语义）。
  ValueNotifier<double?> get duration => _duration;

  /// 播放态快照。
  ValueNotifier<TransportView> get view => _view;

  Track? get current => playlist.current;
  bool get playing => player.playing;
  bool get loading => _loading;

  /// 熔断：一轮里每首都失败过，已停止自动跳转。canplay 后自动复原。
  bool get circuitOpen => _circuitOpen;

  /// 自上次真正可播（canplay）以来累计的失败次数。
  int get consecutiveFailures => _consecutiveFailures;

  /// 自动播放被拦时的文案，供界面画常驻提示条。
  String? get blockedMessage => _blockedMessage;

  double get volume => player.volume;
  bool get muted => player.muted;

  // -- 编排 ----------------------------------------------------------------

  /// 播放 [id] 指向的曲目。找不到 id 时什么都不做（不碰驱动、不弹提示）。
  Future<void> playTrack(String id, {bool autoplay = true}) async {
    final track = playlist.byId(id);
    if (track == null) return;
    // 换成别的曲目了：上一条 1400ms 待跳定时器与「等用户手势」状态都作废。
    _cancelPendingSkip();
    _blockedMessage = null;
    _blockedRetries = 0;
    playlist.setCurrentById(id);
    await _load(track, autoplay: autoplay);
  }

  /// 播放 / 暂停。没有当前曲目时从第一首开始。
  ///
  /// 播放分支只有一条路（终审 I2）：内核里已经挂着这一首就**原地续播**
  /// （[resume]，等价原版 `audio.play()`，进度纹丝不动），根本没有这首才
  /// [playTrack] 加载。以前这里做 `load + seek(resumeAt)`，暂停再点播放会整首
  /// 重载 —— 一下静音、画面转圈、进度先跳 0 再跳回来。
  Future<void> togglePlay() async {
    if (playlist.size == 0) {
      toasts.info('播放列表为空，请先添加音频文件');
      return;
    }
    final track = playlist.current;
    if (track == null || player.track == null) {
      await playTrack((track ?? playlist.tracks.first).id);
      return;
    }
    if (player.playing) {
      await player.pause();
      return;
    }
    if (player.track?.id != track.id) {
      // 列表指针与内核里加载的不是同一首（切过列表没接上）：按新的一首加载。
      await playTrack(track.id);
      return;
    }
    // 同一首：与锁屏 / 通知栏的播放键共用同一个入口，不留两份实现。
    await resume();
  }

  /// 幂等暂停：睡眠定时器到点时调用。
  ///
  /// 不能拿 [togglePlay] 顶替 —— 那是「切换」语义：定时器触发的那一刻用户可能
  /// 刚好手动暂停过，再 toggle 一下就把音乐放出来了。这里只保证「此刻是暂停」。
  Future<void> pause() async {
    await player.pause();
    _publish();
  }

  /// 从暂停处继续：从原位置接着放，而不是从头开始。
  ///
  /// 系统侧（锁屏 / 通知栏 / 媒体键）与界面播放按钮共用这一条（[togglePlay]
  /// 的播放分支），因此「同一首」的判定只有一处 —— 原版 `togglePlay` 在已加载
  /// 同一首时只调 `audio.play()`，位置纹丝不动。
  Future<void> resume() async {
    final track = playlist.current;
    if (track == null) {
      if (playlist.size == 0) {
        toasts.info('播放列表为空，请先添加音频文件');
        return;
      }
      // 停止过（当前指针已清空）但列表还有歌：从第一首重新开始。
      await playTrack(playlist.tracks.first.id);
      return;
    }
    if (player.track?.id != track.id) {
      await playTrack(track.id);
      return;
    }
    // 被拦状态在真的能出声时清掉。
    _blockedMessage = null;
    _blockedRetries = 0;
    await player.resume();
    _publish();
  }

  /// 停止播放：暂停、清空当前曲目（界面与系统侧都回到空态），**列表原样保留**。
  ///
  /// 只 `player.stop()` 不够：那样 `playlist.current` 还在，推给系统的快照仍
  /// 带着上一首的标题与封面，通知栏会挂着一条「停止的歌」。所以这里连指针一
  /// 起清掉，[PublishedSnapshot.title] 才会变空、系统侧才会撤掉控件。
  ///
  /// 清掉指针之后还要把这份现场落盘（终审 R2，走 [onStopped] →
  /// `PlayerState.flushPersist`）：prefs 的 `currentId` 是还原时光标的第一权威，
  /// 留着停止前那个值，重启就会复活用户明明停掉的那一首。落盘是 **await 过的**
  /// （R2 残留），所以「停止 → 立刻杀进程」也不留空档。
  Future<void> stopPlayback() async {
    _cancelPendingSkip();
    _blockedMessage = null;
    _blockedRetries = 0;
    _loading = false;
    await player.pause();
    // pause 之后再卸掉内核里已加载的媒体：停止＝回到「什么都没加载」，
    // 下一次 resume() 会走「加载 + 自动播放」那条兜底。
    await player.stop();
    playlist.clearCurrent();
    _position.value = 0;
    _buffered.value = 0;
    _duration.value = null;
    _publish();
    // 指针没了 = 存档现场变了，必须落一次盘，而且**等它落完**
    // （终审 R2 + 它的残留，见 [onStopped]）。
    await onStopped?.call();
  }

  /// 下一首。[auto] 为 true 表示是播放器自己的动作（跳损坏、播完自动续），
  /// 交给 Playlist 决定单曲循环下原地重播。
  Future<void> next({bool auto = false}) async {
    final index = playlist.nextIndex(auto: auto);
    if (index < 0) return;
    await playTrack(playlist.tracks[index].id);
  }

  /// 上一首：直接切到上一首，与 [next] 对称。
  ///
  /// **不再有「已播放超过 3 秒先回本曲开头」那条约定**（原 `kPrevRestartAfter`）。
  /// 它从 Apple Music 那套「上一首按钮兼作回开头」的交互抄来，实际后果是：用户
  /// 听着半首歌按上一首 / 右滑切歌，**并没有换歌**，而是当前这首从 0:00 重来 ——
  /// 就是用户报的「有的时候按上一曲、下一曲切歌，没有正常切其他歌曲，而是从头
  /// 开始播放」。三处证据说明这条约定在这个产品里是错的：
  ///   1. React 端的手势（`App.tsx:485`）与系统媒体会话（`media-session.tsx:277`）
  ///      一直走 `playPrevTrack`（无条件切歌），只有按钮 / 键盘这条链走 `playPrev`
  ///      —— 同一个「上一首」在同一端上有两套语义，本身就是 bug；
  ///   2. 国内主流播放器（QQ 音乐、网易云音乐）的「上一首」就是换歌，回开头点
  ///      进度条；用户对「上一首」的预期统一是「切上一首」；
  ///   3. 锁屏 / 通知栏 / 耳机线控 / 键盘媒体键（`media_session_bridge.dart`）与
  ///      舞台右滑（`ui/stage.dart:160`）都汇到这一个入口 —— 它们必须换歌。
  /// React 端已同步改成无条件切歌（`src/state/player.tsx` 的 `playPrev`），两端
  /// 同一条语义。
  Future<void> previous() async {
    if (playlist.size == 0) return;
    final index = playlist.prevIndex();
    if (index < 0) return;
    await playTrack(playlist.tracks[index].id);
  }

  /// 循环切换播放模式（列表 → 单曲 → 随机）。
  PlayMode cycleMode() {
    final mode = playlist.cycleMode();
    // 同一个 key：连点只在原位置改文案并重新计时，不叠一条新的（player.tsx:346）
    toasts.show(
      '播放模式：${playModeLabel(mode)}',
      key: 'play-mode',
      durationMs: 2000,
    );
    _publish();
    return mode;
  }

  Future<bool> seekTo(double seconds) => player.seek(seconds);

  Future<bool> seekBy(double delta) => player.seekBy(delta);

  /// 播放列表被**外部**改动（冷启动还原、导入、删除、清空）后补推一次视图。
  ///
  /// 正常切歌都会经 [playTrack] / [next] 等入口自己 publish；只有「不经过播放
  /// 编排、直接改 Playlist」的路径不会产生任何播放器事件。少了这一下，界面与
  /// 系统通知栏会停在旧快照上（冷启动后明明有当前曲目，却显示「未选择曲目」）。
  void syncView() => _publish();

  Future<void> setVolume(double value) async {
    await player.setVolume(value);
    // volumechange 事件是异步投递的；这里顺手推一次，调用方 await 完就能读到。
    _publish();
  }

  Future<void> toggleMute() async {
    await player.toggleMute();
    _publish();
  }

  /// 页面里一次真实交互：把被拦住的播放再拉一次，最多 [kMaxAutoplayRetries] 次。
  /// 额度用尽就**当场收手**：撤掉横幅、给一句 [kAutoplayGaveUpMessage] 的错误提示，
  /// 让用户自己点播放按钮 —— 既不许无限打转，也不许留一条还在、但点了没反应的
  /// 死横幅（第 3 轮 I2，原版 `player.tsx:204-208` 同一支）。
  /// 反过来，只要这一次真的出声了就当场把横幅收掉（终审 R3）。
  ///
  /// 重试走**原地续播**（终审 I5，对齐原版 `resumeAutoplay()` 里那句
  /// `player.play()`）：内核里已经挂着这一首就只 `resume()`，不再 `load`。
  /// 两条理由：① 重载会把进度清零，「被拦之后随手点一下」不该让歌从 0:00
  /// 重新开始；② 现在手势入口是全局的（`ui/autoplay_gate.dart`），播放按钮
  /// 那颗自己也会走 [togglePlay]，两边都用重载就会互相打断 —— 原版注释里
  /// 「交给它们，别互相打断」防的就是这个。只有内核里根本没有这首
  /// （被 [stopPlayback] 卸掉过）才回到「加载 + 自动播放」。
  Future<void> userGesture() async {
    final track = playlist.current;
    if (_blockedMessage == null || track == null) return;
    // 用户自己的操作已经把播放拉起来了（原版 `if (!player.paused)` 那一支，
    // player.tsx:200-205）：这种手势**不花额度**，只把还挂着的横幅收掉。
    if (player.playing) {
      _clearBlocked();
      return;
    }
    if (_blockedRetries >= kMaxAutoplayRetries) {
      // 额度用尽＝这一轮自动恢复放弃了。原版在同一位置（`player.tsx:204-208`）
      // 做的是 `clearPendingAutoplay()` + `hideNotice()` + 一句 error 级提示，
      // 三支缺一不可：只 `return` 的话横幅还在，而横幅上那颗「继续播放」
      // （`ui/panel.dart`）此后每次点击都走到这里原样返回 —— 用户面对的是一个
      // 永远不动的死按钮，还一句解释都没有（第 3 轮 I2）。
      //
      // 撤状态走 [_clearBlocked]（连额度一起归零）：横幅一撤，后面的手势在
      // 「没有被拦」那句就返回，不会再碰内核；真又被拦住了（新的 BlockedEvent）
      // 才重新拿到一整轮额度，与原版同一外延。
      _clearBlocked();
      // 错误级 + 固定 key：`ToastState.error` 自带 `error:<文案>` 去重，
      // 同一条不叠行、重新计时（第 3 轮 I2 第 3 条的规矩）。
      toasts.error(kAutoplayGaveUpMessage);
      return;
    }
    _blockedRetries += 1;
    if (player.track?.id == track.id) {
      await player.resume();
    } else {
      await player.load(track, autoplay: true);
    }
    // 重试成功即收尾（终审 R3，原版 `player.play()` 返回真值那一段：
    // `clearPendingAutoplay()` + `hideNotice()`）。从前这里只在另外三处
    // （[resume] / [playTrack] / [stopPlayback]）清横幅，于是「点了一下空白、
    // 歌响了、横幅还挂着」——第 1 轮那批 gate 用例全用永远抛错的驱动，
    // 正好看不见成功那一支。
    //
    // `load(autoplay: true)` 那一支这里读不到结果（播放是 fire-and-forget，
    // 成功经 StateChangedEvent 回来），所以同一条清横幅规则也挂在事件侧
    // （见 [_onPlayerEvent] 的 `StateChangedEvent`）：两条路合起来才是原版
    // 「只要观察到真的在播就 hideNotice」。
    if (player.playing) _clearBlocked();
  }

  /// 停掉订阅与播放器。进度 notifier 不销毁：界面可能还挂着监听，等它自己放。
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _cancelPendingSkip();
    await _sub.cancel();
    await player.dispose();
  }

  // -- 内部 ----------------------------------------------------------------

  Future<void> _load(Track track, {required bool autoplay}) async {
    // 换曲后旧进度立刻作废：原版 goTo 把 time / buffered 归零、
    // duration 先取曲目自己的值，等内核回报再校正（player.tsx:264-266）。
    _position.value = 0;
    _buffered.value = 0;
    _duration.value = track.hasDuration ? track.duration : null;
    _publish();
    await player.load(track, autoplay: autoplay);
  }

  void _syncProgressFrom(AudioPlayer source) {
    _position.value = source.position;
    _buffered.value = source.buffered;
    _duration.value = source.duration;
  }

  /// 把内核报出来的真实时长补回当前曲目（只填空缺，每条曲目一次）。
  ///
  /// 为什么必须有这一手：`--:--` 的成因里有一支是「探针没赶上」而不是「这个文件
  /// 没有时长」——3 秒预算、大文件首开、盘在寻道、媒体线程排队都算。歌一旦播起来，
  /// 时长就是内核的既有事实，这一格不该再空着；而且不补的话，列表会一直停在
  /// `--:--` 直到下次启动的重探（用户 2026-11-30 报的就是这条）。
  ///
  /// 只在这里改 `Track.duration` 并 `_publish()`：`TransportView` 的展示快照里
  /// 带了时长，快照一变订阅者就会收到通知，舞台 / 控制条当场就能显示总时长。
  /// 列表那一栏由装配层接的 [onDurationLearned] 负责落库 + 重绘。
  void _adoptReportedDuration(double? reported) {
    if (reported == null || !reported.isFinite || reported <= 0) return;
    final track = playlist.current;
    if (track == null || track.hasDuration) return;
    track.duration = reported;
    _publish();
    try {
      onDurationLearned?.call(track);
    } catch (_) {
      // 落库 / 重绘是增值项，不许把播放事件链路带崩。
    }
  }

  void _onPlayerEvent(PlayerEvent event) {
    if (_disposed) return;
    switch (event) {
      case LoadingEvent(:final loading):
        _loading = loading;
        _publish();
      case CanplayEvent(:final duration):
        if (duration != null) _duration.value = duration;
        _adoptReportedDuration(duration);
        // 唯一清零点：真的能播了才算这一轮的失败结束。
        // 挪到 timeupdate / statechange 上，坏文件先出一声再崩就能把计数洗掉，
        // 熔断永远不会触发（原版靠这条保证「坏列表只走一圈」）。
        _consecutiveFailures = 0;
        _cancelPendingSkip();
        // 同一次「真能播」也要摘掉本轮失败打上的角标：mpv 的非致命日志
        // （外挂 .lrc 读取失败之类）会先把曲目标「损坏」，紧接着同一首照样
        // canplay、歌一直在响 —— 角标留在标题旁就是假故障（用户真机复现）。
        // 真坏文件走不到这里：open 失败不会发 canplay。
        playlist.current?.broken = false;
        if (_circuitOpen) {
          _circuitOpen = false;
          toasts.info('播放已恢复');
        }
        _publish();
      case TimeUpdateEvent(:final position, :final duration):
        _position.value = position;
        if (duration != null) _duration.value = duration;
        _adoptReportedDuration(duration);
        // 这里只动进度：绝不 _publish()，否则每帧都重建整棵界面。
        _recordIfAudible(position);
      case StateChangedEvent(:final playing):
        // statechange(true) 不清零失败计数：它之后仍可能立刻崩。
        //
        // 但它**是**「真的出声了」这件事的现场证据（终审 R3）：横幅的语义就是
        // 「等用户点一下」，歌已经在响还挂着那条提示就是假故障。走 `load`
        // 那条重试路时结果只能从这里回来（`AudioPlayer.load(autoplay: true)`
        // 不等播放结果），所以规则挂在事件侧而不只挂在 [userGesture] 里。
        if (playing && _blockedMessage != null) {
          _clearBlocked();
          return;
        }
        _publish();
      case BufferedEvent(:final end):
        // 缓冲条只走独立 notifier，与 timeupdate 一样绝不 _publish()。
        _buffered.value = end;
      case CompletedEvent():
        // 原版 `ended` -> playNext({auto: true})（player.tsx:441）。熔断时停手，
        // 与损坏跳转同一条件；单曲循环由 Playlist.nextIndex(auto) 决定原地重播。
        if (circuitOpen) return;
        unawaited(next(auto: true));
      case VolumeEvent():
        _publish();
      case ErrorEvent(:final message):
        _handleFailure(message);
      case BlockedEvent(:final message):
        _blockedMessage = message;
        toasts.error(message);
        _publish();
    }
  }

  /// 只有真出声（位置推过 0）才记账；同一首 500ms 内不重复记。
  void _recordIfAudible(double position) {
    if (position <= 0) return;
    final track = playlist.current;
    if (track == null) return;
    final now = _now();
    if (track.id == _lastRecentId && now - _lastRecentAt < kRecentDedupeMs) {
      return;
    }
    _lastRecentId = track.id;
    _lastRecentAt = now;
    recent.record(track, at: DateTime.fromMillisecondsSinceEpoch(now));
  }

  void _handleFailure(String message) {
    final track = playlist.current;
    if (track != null) {
      track.broken = true;
      // 曲名必须用「」括起来：直接塞进圆括号会读成一句道歉
      // （歌名恰好叫《對不起》时就是「…请稍后重试（對不起）」）。
      final title = track.title.trim();
      toasts.show(
        title.isEmpty ? message : '「$title」$message',
        key: 'broken-${track.id}',
        durationMs: 5000,
      );
    }
    _consecutiveFailures += 1;
    final limit = max(1, playlist.size);
    if (_circuitOpen || _consecutiveFailures >= limit) {
      _openCircuit();
      return;
    }
    _scheduleSkip();
  }

  /// 熔断：停手、暂停、常驻提示，不再排任何自动跳。
  void _openCircuit() {
    _cancelPendingSkip();
    _circuitOpen = true;
    toasts.show(
      '播放列表中的曲目都无法播放，已停止自动跳转。请检查音频文件后重新添加。',
      key: 'circuit',
      durationMs: 6400,
    );
    unawaited(player.pause().whenComplete(_publish));
    _loading = false;
    _publish();
  }

  void _scheduleSkip() {
    _cancelPendingSkip();
    _cancelSkip = _schedule(
      const Duration(milliseconds: kBrokenSkipDelayMs),
      () {
        _cancelSkip = null;
        if (_disposed || _circuitOpen) return;
        unawaited(next(auto: true));
      },
    );
  }

  void _cancelPendingSkip() {
    _cancelSkip?.call();
    _cancelSkip = null;
  }

  /// 收掉「等用户点一下」的现场：文案、额度、界面三样一起清（终审 R3）。
  ///
  /// 等价原版 `resumeAutoplay` 成功那一支的 `clearPendingAutoplay()` +
  /// `hideNotice()` —— 那两个动作在原版里就是一起做的，别只做一个。
  void _clearBlocked() {
    _blockedMessage = null;
    _blockedRetries = 0;
    _publish();
  }

  void _publish() {
    if (_disposed) return;
    _view.value = TransportView(
      playing: player.playing,
      loading: _loading,
      circuitOpen: _circuitOpen,
      blocked: _blockedMessage,
      current: playlist.current,
      mode: playlist.mode,
      volume: player.volume,
      muted: player.muted,
    );
  }

  static CancelDelay _timerSchedule(Duration delay, void Function() callback) {
    final timer = Timer(delay, callback);
    return timer.cancel;
  }
}
