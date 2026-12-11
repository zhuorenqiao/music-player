// test/ui/panel_harness.dart
//
// 面板的测试装配壳：真状态层 + 内存 prefs + 临时目录仓储，播放列表与最近
// 条目都是构造出来的假数据 —— 不读文件、不碰音频内核（`FakeAudioDriver`
// 只记调用，不会打开任何东西）。
//
// 为什么不塞 `lib/`：面板本身不该有「测试模式」分支。三个状态层都是真的，
// 面板看到的依赖与线上完全一致；只有两处假：播放列表的内容（由 [titles]
// 生成）和播放器要展示的两种常驻提示（[notice] / [circuitOpen]）——
// 后两者由子类覆写 getter 提供，不动真实状态。
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:light_music/core/app_prefs.dart';
import 'package:light_music/cover/cover_disk_cache.dart';
import 'package:light_music/cover/cover_source.dart';
import 'package:light_music/library/import_service.dart';
import 'package:light_music/library/library_repository.dart';
import 'package:light_music/library/recent_store.dart';
import 'package:light_music/lyrics/lyrics_source.dart';
import 'package:light_music/lyrics/query.dart';
import 'package:light_music/lyrics/upstream.dart';
import 'package:light_music/playback/audio_driver.dart';
import 'package:light_music/playback/audio_player.dart';
import 'package:light_music/playback/playlist.dart';
import 'package:light_music/playback/track.dart';
import 'package:light_music/playback/transport_controller.dart';
import 'package:light_music/state/cover_state.dart';
import 'package:light_music/state/library_state.dart';
import 'package:light_music/state/media_refresh_state.dart';
import 'package:light_music/state/panel_controller.dart';
import 'package:light_music/state/player_state.dart';
import 'package:light_music/state/recent_state.dart';
import 'package:light_music/state/toast_state.dart';
import 'package:light_music/theme/theme_state.dart';
import 'package:light_music/ui/panel.dart';

/// 一曲 226 秒：两条 = 452 秒 = `7:32`（m:ss，分钟不补零），统计行用例按这个值断言。
const double kHarnessDuration = 226;

class PanelHarness {
  PanelHarness({
    List<String> titles = const <String>[],
    int recentCount = 0,
    this.notice,
    this.circuitOpen = false,
    this.tall = false,
  }) : _directory = Directory.systemTemp.createTempSync('light-panel') {
    playlist = Playlist.fromTracks(<Track>[
      for (var i = 0; i < titles.length; i++)
        Track(
          id: '$i',
          src: '/$i.flac',
          title: titles[i],
          artist: '某人',
          album: '某专辑',
          duration: kHarnessDuration,
        ),
    ]);
    toasts = ToastState();
    library = LibraryState(
      prefs: AppPrefs.inMemory(),
      repo: LibraryRepository(directory: _directory.path),
      importer: ImportService(playlist: playlist, toasts: toasts),
      toasts: toasts,
    );
    player = _harnessPlayer = _HarnessPlayer(
      playlist,
      notice: notice,
      breaker: circuitOpen,
    );
    recent = RecentState(RecentStore(AppPrefs.inMemory()));
    for (var i = 0; i < recentCount; i++) {
      recent.store.record(
        Track(
          id: 'r$i',
          src: '/r$i.flac',
          title: '旧歌$i',
          artist: '旧人',
          duration: 180,
        ),
        at: DateTime.fromMillisecondsSinceEpoch(1700000000000 - i * 60000),
      );
    }
    // 历史里的 id 都不在当前列表里：刷新一次把「已失效」标出来（循环体是
    // 同步执行的，通知排在微任务里，首帧之前就已生效）。
    if (recentCount > 0) {
      unawaited(recent.refresh(const <String>{}));
    }
    // M2b T10：面板的封面显示层。真 CoverState + 恒打不通的假网络替身
    //（面板用例不验封面匹配，只验 resolver 的第 1 级内嵌路径与生成卡）。
    cover = CoverState(
      json: const _NoJson(),
      bytes: const _NoBytes(),
      diskStore: CoverDiskStore(directory: _directory.path),
      artistImageDirectory: _directory.path,
    );
    // 表头那颗「重新获取封面与歌词」也读一份状态机：面板用例不点它，
    // 离线替身保证误点时只会提示、不会真发请求。
    mediaRefresh = MediaRefreshState(
      library: library,
      cover: cover,
      matcher: const _NoLyrics(),
      toasts: toasts,
      sleep: (_) async {},
      isOnline: () => false,
    );
    // M3 T7：面板的卡面 alpha 走 glassLevel——外观状态机同场注册。
    theme = ThemeState.unloaded();
  }

  /// 面板内容区的高度。非 tall 时由外层约束（测试里是 700）决定。
  final bool tall;

  /// 播放器要展示的被拦文案；null 表示没有被拦。
  final String? notice;

  /// 熔断（全列表失败）状态。
  final bool circuitOpen;

  final Directory _directory;

  late final Playlist playlist;
  late final ToastState toasts;
  late final LibraryState library;
  late final PlayerState player;
  late final RecentState recent;
  late final CoverState cover;
  late final MediaRefreshState mediaRefresh;
  late final ThemeState theme;

  /// 假播放器本体（只覆写两条 getter），用 [PlayerState] 的静态类型拿不到。
  late final _HarnessPlayer _harnessPlayer;

  /// 「继续播放」被点了几次（终审 I5 / ledger T28：这条从前没有断言）。
  int get gestureCalls => _harnessPlayer.gestures;

  Widget build({
    bool flush = false,
    double frostLevel = 0,
    String coverPath = '',
    // 表头那颗「隐藏播放列表」（2026-12-10 起三种皮肤都有）：只有桌面左栏传，
    // 弹层（flush）不传。
    VoidCallback? onCollapse,
    // 「定位当前」的桥：统计行只在面板为播放列表 tab 时露出按钮。
    PanelLocateController? locateController,
    // 换成别的子树（例如「先摆一个按钮、点它再弹出播放列表弹层」的探针）：
    // 状态层照旧由本壳提供，只是 Panel 不再是根。
    Widget? child,
  }) => MultiProvider(
    providers: [
      ChangeNotifierProvider<LibraryState>.value(value: library),
      ChangeNotifierProvider<PlayerState>.value(value: player),
      ChangeNotifierProvider<RecentState>.value(value: recent),
      ChangeNotifierProvider<CoverState>.value(value: cover),
      ChangeNotifierProvider<MediaRefreshState>.value(value: mediaRefresh),
      ChangeNotifierProvider<ThemeState>.value(value: theme),
      ChangeNotifierProvider<PanelController>(create: (_) => PanelController()),
    ],
    child: SizedBox(
      height: tall ? 700 : null,
      child:
          child ??
          Panel(
            flush: flush,
            frostLevel: frostLevel,
            coverPath: coverPath,
            onCollapse: onCollapse,
            locateController: locateController,
          ),
    ),
  );

  void dispose() {
    player.dispose();
    library.dispose();
    recent.dispose();
    cover.dispose();
    mediaRefresh.dispose();
    theme.dispose();
    toasts.dispose();
    if (_directory.existsSync()) {
      _directory.deleteSync(recursive: true);
    }
  }
}

/// 面板用例不碰网络：json / bytes 一被问就回失败（面板只读 resolver 的
/// 内存值，这两个替身根本不会被触发）。
///
/// 歌词替身同样只回错误：面板不验刷新按钮的实际刷新，只验它在那里。
class _NoLyrics implements LyricsMatcher {
  const _NoLyrics();

  @override
  Future<LyricsMatch> match(
    LyricsQuery query, {
    CancelToken? cancel,
    bool useCache = true,
  }) async => const LyricsMatch(status: 'error', message: '面板用例不联网');
}

class _NoJson implements HttpJsonClient {
  const _NoJson();

  @override
  Future<JsonOutcome> getJson(
    Uri url, {
    required Duration timeout,
    required Map<String, String> headers,
  }) async => const JsonNetwork();
}

class _NoBytes implements ImageBytesClient {
  const _NoBytes();

  @override
  Future<ImageBytesOutcome> getBytes(
    Uri url, {
    required Duration timeout,
  }) async => const ImageBytesNetwork();
}

/// 只覆写两条提示 getter 的播放器：其余行为全是真 [PlayerState]。
class _HarnessPlayer extends PlayerState {
  _HarnessPlayer(Playlist playlist, {this.notice, this.breaker = false})
    : super(
        prefs: AppPrefs.inMemory(),
        transport: TransportController(
          player: AudioPlayer(FakeAudioDriver()),
          recent: const _NoRecent(),
          toasts: const _NoToasts(),
          playlist: playlist,
        ),
      );

  final String? notice;
  final bool breaker;

  /// 被点到的「继续播放」次数：真 `userGesture` 会去碰内核，这里只计数。
  int gestures = 0;

  @override
  Future<void> userGesture() async {
    gestures += 1;
  }

  @override
  String? get blockedMessage => notice;

  @override
  bool get circuitOpen => breaker;
}

/// fake 内核用：不记最近播放。
class _NoRecent implements RecentRecorder {
  const _NoRecent();

  @override
  void record(Track track, {DateTime? at}) {}
}

/// fake 内核用：吞掉全部提示（面板自己的提示走 [PanelHarness.toasts]）。
class _NoToasts implements ToastSink {
  const _NoToasts();

  @override
  void show(String message, {String key = '', int durationMs = 3200}) {}

  @override
  void info(String message) {}

  @override
  void error(String message, {int durationMs = 3200}) {}
}
