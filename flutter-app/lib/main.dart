// lib/main.dart
//
// 组合根：所有平台对象在这里连线并预热，然后才 runApp。
//
// 三件事必须发生在首帧之前（spec §9 首帧不闪、§7.2 媒体会话）：
//   1. `AppPrefs.ready()`：shared_preferences 的读取是同步的，句柄没预热时
//      读到的是「没有存档」，界面会先画一帧默认态再跳变；
//   2. 曲库还原（`library.restore()`）：列表没就位就 attach 媒体会话，推给
//      系统的是空快照，通知栏会先闪一下「没有在播」；
//   3. 媒体会话附着（`coordinator.attach()`）：但它**必须有上限** —— 见
//      [kMediaSessionAttachTimeout]，会话起不来只是少一组系统控件，界面照常起。
//
// 通知权限不在启动时申请（T22 修正）：Android 13+ 的弹窗由
// `FlutterMediaSession.activate()` 在 attach 里自己弹，这里只查询结果
// （[notificationPermissionGranted]，绝不 prompt），供界面提示条用真实状态。
// 被拒也不阻断播放，只是通知栏控件拿不到（界面另给 info 级提示）。
//
// 界面层不 new 任何业务对象：`LightMusicApp(bootstrap: ...)` 只拿建好的三个
// 状态层与提示条（注册给 provider 的事在 `app.dart`）。状态层本身不认识播放
// 编排，列表改动后的收尾由这里的 [_playlistChangeHandler] 接到
// [TransportController] 上。
import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
// 只取 MediaKit.ensureInitialized：包里的 Playlist 与我们的歌单模型重名。
import 'package:media_kit/media_kit.dart' show MediaKit;
import 'package:flutter/services.dart' show SystemChrome, SystemUiMode;

import 'app.dart';
import 'core/app_paths.dart';
import 'core/app_prefs.dart';
import 'core/device_profile.dart';
import 'core/platform_files.dart';
import 'core/platform_services.dart';
import 'core/screen_wake_lock.dart';
import 'core/storage_keys.dart';
import 'library/audio_info_duration_opener.dart';
import 'library/duration_probe.dart';
import 'library/import_service.dart';
import 'library/library_repository.dart';
import 'library/recent_store.dart';
import 'lyrics/kugou_lyrics.dart';
import 'lyrics/lyrics_cache.dart';
import 'lyrics/lyrics_prefetch.dart';
import 'lyrics/lyrics_source.dart';
import 'lyrics/manual_lyrics.dart';
import 'lyrics/netease_lyrics.dart';
import 'lyrics/page_client.dart';
import 'lyrics/qishui_lyrics.dart';
import 'lyrics/relay_lyrics.dart';
import 'lyrics/translate_cache.dart';
import 'lyrics/translate_source.dart';
import 'lyrics/upstream.dart';
import 'metadata/cover_image.dart';
import 'playback/audio_driver.dart';
import 'playback/audio_player.dart';
import 'playback/flutter_media_session_bridge.dart';
import 'playback/media_kit_driver.dart';
import 'playback/media_session_bridge.dart';
import 'playback/playlist.dart';
import 'playback/screen_awake_keeper.dart';
import 'playback/transport_controller.dart';
import 'playback/track.dart';
import 'cover/artist_image.dart';
import 'cover/cover_disk_cache.dart';
import 'cover/cover_source.dart';
import 'cover/generated_artwork.dart';
import 'theme/fallback_fonts.dart';
import 'theme/theme_state.dart';
import 'state/cover_state.dart';
import 'state/library_state.dart';
import 'state/bilingual_state.dart';
import 'state/lyrics_page_controller.dart';
import 'state/lyrics_state.dart';
import 'state/media_refresh_state.dart';
import 'state/page_anim_pref.dart';
import 'state/player_state.dart';
import 'state/recent_state.dart';
import 'state/sleep_timer_state.dart';
import 'state/spectrum_state.dart';
import 'state/toast_state.dart';
import 'wave/spectrum.dart';

/// 媒体会话附着的上限。`activate()` 会抛（Android 没有 Activity 时 `NO_ACTIVITY`）
/// 也可能长时间不返回（13+ 要等用户点系统权限对话框），而它一旦把启动扣住，
/// `runApp` 就永远不会跑 —— 用户看到的是一片空白窗口，连错误都没有。
///
/// 3 秒足够让正常设备连上（Android 起前台服务 / Windows 初始化 SMTC 都是毫秒级）；
/// 超时就当会话不可用：没有通知栏 / 锁屏控件，播放与界面照常。
const Duration kMediaSessionAttachTimeout = Duration(seconds: 3);

/// 通知权限查询的上限：同样是一次平台往返，不值得让首帧等它。
const Duration kNotificationQueryTimeout = Duration(seconds: 3);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 电视 / 手机分流：必须早于任何按键与首帧（遥控器方向键在电视上要让位给
  // Focus 遍历，见 core/device_profile.dart 与 core/shortcuts.dart）。这一次
  // 平台往返只查两条系统特性，毫秒级；失败按非电视处理，不拖启动。
  await DeviceProfile.detect();
  // Web：韩文兜底字体（Noto Sans KR 谚文子集 2.26MB）在启动时就并发拉起。
  // 引擎的韩文分片要从 `fonts.gstatic.com` 现拉、国内基本拉不全 —— 韩语歌词
  // 就会一行方块（见 theme/fallback_fonts.dart）。**不 await**：这一份只影响
  // 韩文，绝不拿它拖首帧；后面 prefs / 曲库还原那几百毫秒与开屏的 2 秒足够它落地。
  unawaited(ensureKoreanFallbackLoaded());
  // 沉浸式全屏：Flutter 视图铺到状态栏与手势条**底下**。不开这一档，窗口本身
  // 就在状态栏下沿截止，顶部会留一条系统给的黑边 —— 页面背景（渐变 + 播放卡）
  // 再满也盖不到它。现在由界面自己填满：卡面一直画到屏幕四边，内容按 insets
  // 内缩（见 `ui/shell.dart` 的 `contentInsets`）。
  // 只在移动端调：Windows 桌面没有系统栏，平台通道也不实现这个方法。
  if (defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS) {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }
  // media_kit 的原生库要在创建 Player 之前初始化。
  MediaKit.ensureInitialized();
  final prefs = await AppPrefs.ready();
  // Web：把 IndexedDB 里的封面 / 歌词缓存预热进内存（桌面是空操作）——
  // 封面要在首帧同步拿到 ImageProvider，就必须先把字节读进来。
  await platformWarmAssets();
  // 数据目录：桌面 = path_provider 的应用支持目录；Web = 固定虚拟前缀
  // （浏览器不给真实路径，所有持久化走 IndexedDB / localStorage）。
  final dataDirectory = await resolveDataDirectory();
  final bootstrap = await buildBootstrap(
    prefs: prefs,
    dataDirectory: dataDirectory,
    driver: MediaKitDriver(),
    // 生成卡（第四级封面）得先栅格化成文件，系统才读得到：交给平台桥，
    // 目录与在线封面 / 内嵌封面并列，随时可删可重建。
    bridge: FlutterMediaSessionBridge(
      artwork: GeneratedArtworkCache(directory: '$dataDirectory/artwork'),
    ),
    // 生产上才真的用 Future.delayed 排 4s 慢提示 / 25s 自动重试。
    // buildBootstrap 的默认是不排 Timer 的挂起延时（见参数注释），因为所有
    // testWidgets 都跑在 FakeAsync 里，收尾时要求「没有 pending Timer」。
    lyricsDelay: Future.delayed,
    // 预取（封面 400ms / 歌词 350ms 串行节流）也必须用真延时：默认的挂起延时
    // 会让循环在第一条之后永远停住。
    prefetchDelay: Future.delayed,
    mediaPrefetch: true,
    // 播放期间屏幕常亮（安卓窗口 flag）。放在这里而不是 buildBootstrap 的默认
    // 值里：测试装配一律走 noop，绝不碰 Activity 的平台通道。
    screenWakeLock: const SystemScreenWakeLock(),
  );
  // 生产入口才打开 2 秒开屏；测试里直接构造 LightMusicApp 时默认跳过。
  runApp(LightMusicApp(bootstrap: bootstrap, showSplash: true));
  // 本版第一次启动：把旧档案里「被旧探针判过、但时长仍 missing」的曲目补探
  // 一轮。放在 runApp 之后，不挡首帧；标记写在 prefs，之后不再重跑。
  unawaited(bootstrap.library.repairDurationOnUpgrade());
}

/// 建对象、恢复存档、挂上媒体会话。测试可注入假 driver / 假 bridge。
///
/// [notificationGranted] 为 null 时按 [queryNotificationPermission]（默认
/// [notificationPermissionGranted]）查询当前状态；直接传 bool 可跳过查询。
/// [mediaSessionAttachTimeout] 只在测试里缩短。
/// [durationOpener] 只在测试里注入：生产上先读容器头（audio_decoder），
/// 读不出来再交给 media_kit 的独立内核（I1 —— `ImportService.durationProbe`
/// 从前没有任何赋值点，无标签曲目的时长就永远缺失），排队与 3000ms 预算由
/// [DurationProbe] 统一管。
/// [durationOpenerClose] 与它配对：注入假 opener 时一并注入它的释放接缝，
/// 好让测试断言 [AppBootstrap.dispose] 真的把探测内核关掉了（终审 A2）；
/// 生产上不传，用的是 [MediaKitDurationOpener.dispose]。
Future<AppBootstrap> buildBootstrap({
  required AppPrefs prefs,
  required String dataDirectory,
  required AudioDriver driver,
  required MediaSessionBridge bridge,
  bool? notificationGranted,
  Future<bool> Function()? queryNotificationPermission,
  Duration mediaSessionAttachTimeout = kMediaSessionAttachTimeout,
  Future<double> Function(String source)? durationOpener,
  Future<void> Function()? durationOpenerClose,
  // T15：歌词 / 译文链路的可注入接缝。生产不传，走真实上游与双层缓存；
  // 测试传假替身，避免打网络（见 test/state/lyrics_wiring_test.dart）。
  LyricsMatcher? lyricsMatcher,
  TranslationFetcher? translationFetcher,
  bool? bilingualEnabled,
  String? lyricsCacheDirectory,
  String? translateCacheDirectory,
  // 歌词状态机的两个 detached 延时（4s 慢提示 / 25s 自动重试）。
  // 生产入口 `main()` 显式传 `Future.delayed`；**默认**是一个永不完成的
  // Completer（挂起的 async，不是 Timer）—— 所有 testWidgets 都跑在 FakeAsync
  // 里，收尾断言 `!timersPending`，默认排真 Timer 会让整份集成测试红。
  // 注入本参数即可在测试里精确控制这两个延时（见 lyrics_wiring_test.dart）。
  Future<void> Function(Duration)? lyricsDelay,
  // M2b T8：封面链路的可注入接缝。生产不传，走真 CoverSource（两区直连
  // iTunes + 维基写真 + 双层缓存）；测试传假替身，绝不打网络。注入点模式
  // 与 lyricsMatcher / translationFetcher 相同（:110-122 的现成模板）。
  HttpJsonClient? coverJsonClient,
  ImageBytesClient? coverBytesClient,
  CoverState? coverState,
  String? coverCacheDirectory,
  // 预取节流（封面 400ms / 歌词 350ms 各一次延时语义不同，共用一个接缝即可
  // —— 生产传 Future.delayed；测试默认永不完成，同 lyricsDelay 的防
  // pending-Timer 手法）。
  Future<void> Function(Duration)? prefetchDelay,
  Future<int> Function(List<Track>, {String? currentId})? lyricsPrefetchRun,
  // 新导入批次 / 冷启动后的封面 + 歌词预加载。生产 `main()` 显式开启并配
  // `prefetchDelay: Future.delayed`；测试默认关闭 —— 预取循环会在延时接缝上
  // 挂起，默认开启会让「导入了歌」的用例多出一串无法收尾的后台任务。
  bool mediaPrefetch = false,
  // M3 T5：外观状态机的注入接缝（测试传 load 好的真实例；生产不传，
  // 内部 load）。接缝模式与 lyricsMatcher / translationFetcher 相同。
  ThemeState? themeState,
  // D.3：实时频谱的注入接缝。生产不传，内部按 dataDirectory 建真的
  // SpectrumPipeline；测试传假源，既不解码也不碰平台通道。
  SpectrumSource? spectrumSource,
  // 「播放期间屏幕常亮」的平台出口。生产 `main()` 传 [SystemScreenWakeLock]
  // （安卓窗口 flag）；测试不传，走 [NoopScreenWakeLock]，绝不打平台通道。
  ScreenWakeLock? screenWakeLock,
}) async {
  final toasts = ToastState();
  final recentStore = RecentStore(prefs);
  final playlist = Playlist(tracks: const []);
  final repository = LibraryRepository(directory: dataDirectory);
  final transport = TransportController(
    player: AudioPlayer(driver),
    recent: recentStore,
    toasts: toasts,
    playlist: playlist,
  );
  // 播放期间屏幕常亮：只订阅 view 的 playing 位（进度 tick 不经过这里），
  // 开关走幂等的平台出口；测试默认 noop，生产由 main() 传安卓实现。
  final screenAwake = ScreenAwakeKeeper(
    view: transport.view,
    lock: screenWakeLock ?? const NoopScreenWakeLock(),
  );
  // 探时长用的是**另一台**内核（不是 [driver]）：回填不许打断正在播的曲目。
  // `MediaKitDurationOpener` 里那台 Player 是懒建 + 复用的，从头到尾只有一台，
  // 但「只有一台」不等于「有人关」——释放接缝在这里交进探针，退出时由
  // `AppBootstrap.dispose()` 调用（终审 A2）。
  final probeOpener = durationOpener == null
      ? MediaKitDurationOpener(timeoutMs: kDurationProbeTimeoutMs)
      : null;
  // 生产上先读容器头的时长（audio_decoder），读不出来再交给 media_kit。
  // 测试注入 durationOpener 时完全绕开这一层，行为与旧用例一致。
  final Future<double> Function(String)? opener =
      durationOpener ??
      (probeOpener == null
          ? null
          : AudioInfoDurationOpener(probeOpener.call).call);
  final probe = DurationProbe(
    opener!,
    timeoutMs: kDurationProbeTimeoutMs,
    closeOpener: durationOpenerClose ?? probeOpener?.dispose,
  );
  // 手动 `.lrc` 的应用器（T12）。必须在 ImportService 之前建：ImportService
  // 与 LibraryState.applyLyricsFiles 要**共用同一个实例**（后者读的就是
  // `importer.manualLyrics`），各自 new 一份会让「配对成功」永远落不到库。
  final manualLyrics = ManualLyrics(playlist: playlist, toasts: toasts);
  final importer = ImportService(
    playlist: playlist,
    toasts: toasts,
    covers: const CoverImageWriter(),
    coverDirectory: '$dataDirectory/covers',
    manualLyrics: manualLyrics,
    // 交出去的是**带来路**的那条（`probeOutcome`）而不是裸秒数：回填批次
    // 要不要给这条曲目记「已探测」标记，取决于探不出是**超时**还是
    // **这文件真没有时长**（第 3 轮 C1）。两条从前都是 NaN，接错编译不过。
    durationProbe: probe.probeOutcome,
  );
  final recent = RecentState(recentStore);
  // 全屏歌词页的开合开关（T18）：纯界面态，但要跨「播放卡的点击」与「T19 的
  // 页面本体 / overlay 槽 / 快捷键」三方共用，所以由组合根持有、经 provider 下发。
  final lyricsPage = LyricsPageController();
  // 外观状态机（M3 T5）：换肤 / 玻璃 / 波形 / 歌词色七维。load 在这里 await
  // 完（main() 在 runApp 前，等价 React useLayoutEffect 首帧前挂属性）。
  final theme =
      themeState ??
      await ThemeState.load(
        prefs,
        platformDark: () =>
            WidgetsBinding.instance.platformDispatcher.platformBrightness ==
            Brightness.dark,
      );
  final library = LibraryState(
    prefs: prefs,
    repo: repository,
    importer: importer,
    toasts: toasts,
    // 还原 / 导入 / 删除 / 清空 / 换曲都不经过播放编排，收尾交给装配层
    onPlaylistChanged: _playlistChangeHandler(transport, recent),
  );
  final player = PlayerState(prefs: prefs, transport: transport);

  // 睡眠定时器：到点暂停播放。**在 runApp 之前 restore** —— 上次留下的截止
  // 时刻还在就接着走（重启应用不该让用户的定时器凭空消失）。
  final sleepTimer = SleepTimerState(
    prefs: prefs,
    player: player,
    toasts: toasts,
  );
  await sleepTimer.restore();

  // D.3：实时频谱调度层。
  //
  // 管线本身是纯懒的 —— 只有歌词页打开、且有可解码的本地曲目时才会真的
  // 去读缓存 / 解码（见 SpectrumState.setVisible）。这里只建对象与接线，
  // 不预填整个曲库：为一首没打开的歌解一整条 FLAC 是纯浪费。
  final spectrum = SpectrumState(
    source:
        spectrumSource ??
        SpectrumPipeline(cacheDirectory: '$dataDirectory/spectrum'),
  );
  // 切歌联动：与歌词 / 封面同一条 view 事件源。语义快照变了才调，
  // 进度 tick 不经过这里（SpectrumState 自己会比对 id/句柄去重）。
  void syncSpectrumTrack() => spectrum.setCurrent(player.current);
  player.transport.view.addListener(syncSpectrumTrack);
  // 进度只喂给调度层做「seek 到远处时把下一段跳过去」，不驱动界面重建：
  // SpectrumState.notePosition 里没有 notifyListeners。
  void syncSpectrumPosition() => spectrum.notePosition(player.position.value);
  player.position.addListener(syncSpectrumPosition);
  // 歌词页开合 → 懒启动 / 清表。控制器是 ChangeNotifier，直接挂监听。
  void syncSpectrumVisibility() => spectrum.setVisible(lyricsPage.isOpen);
  lyricsPage.addListener(syncSpectrumVisibility);
  syncSpectrumTrack();
  syncSpectrumVisibility();

  // T15：歌词与双语状态。**顺序承重** —— `library` 必须先建好
  //（`onChanged` 引用它），`lyrics` 在 `library` 之后、`player.ready()` /
  // `library.restore()` 之前建；`bilingual` 紧随 `lyrics`（它构造时就
  // `lyrics.addListener` 并起一轮请求）。
  // 两条链路各有一个可注入接缝；只有「真的需要连上游」时才用真实源。
  // `HttpJsonClientImpl` 的真实内核是懒建到第一次 getJson 的（见 upstream.dart
  // 的说明），所以即便测试注入了假 matcher / fetcher、这里照样可以建它 ——
  // 装配阶段一个 socket 都不碰，也不会触发 testWidgets 的 HttpClient 警告。
  final httpClient = HttpJsonClientImpl();
  // 歌词主源链：LRCLIB →（汽水 → 酷狗 → 网易云）。
  //
  // web 例外：这三家的上游都没有 CORS 头（汽水还要移动端 UA），浏览器直连必然
  // 失败，只会白等预算；改为走 CloudBase 中转（同一套顺序在服务端裁决）。
  // 安卓 / 桌面直连不受浏览器同源策略约束，装配保持原样。
  final webLyrics = kIsWeb;
  final lyricsSource =
      lyricsMatcher ??
      LyricsSource(
        client: httpClient,
        disk: LyricsDiskCache(
          directory: lyricsCacheDirectory ?? '$dataDirectory/lyrics',
        ),
        index: LyricsIndexCache(prefs),
        relay: webLyrics ? RelayLyrics(client: httpClient) : null,
        qishui: webLyrics
            ? null
            : QishuiLyrics(client: httpClient, pageClient: HttpPageClient()),
        kugou: webLyrics ? null : KugouLyrics(client: httpClient),
        netease: webLyrics ? null : NetEaseLyrics(client: httpClient),
        gate: RateLimitGate(),
      );
  final translateSource =
      translationFetcher ??
      TranslateSource(
        client: httpClient,
        disk: TranslationDiskCache(
          directory: translateCacheDirectory ?? '$dataDirectory/translate',
        ),
        index: TranslationIndexCache(prefs),
        // 浏览器直连网易云会被 CORS 拦掉，web 上退机器翻译（MyMemory，CORS 开放）；
        // 安卓 / Windows 人工译文可用，不开这条兜底，保持原有行为。
        machineFallback: kIsWeb,
      );
  final lyrics = LyricsState(
    source: lyricsSource,
    delay: lyricsDelay ?? _neverFireDelay(),
    // 匹配成功写回活对象之后落一次库：与 M1 的回填收尾同一条理由 ——
    // 不落库的话重启就退回「没有歌词」。
    onChanged: () async => library.persist(),
  );
  final bilingual = BilingualState(
    lyrics: lyrics,
    source: translateSource,
    enabled:
        bilingualEnabled ??
        (await prefs.readString(StorageKeys.bilingual)) != '0',
    persistEnabled: (value) =>
        prefs.writeString(StorageKeys.bilingual, value ? '1' : '0'),
  );
  // 「页面切换动画」开关：进 / 出电台、休眠页时那片圆要不要铺。**按屏档分两个
  // 键**（与 React 端同名）：`pageAnim` 小屏档、`pageAnimWide` 大屏档，
  // 两档都缺省开（2026-12-01 起大屏不再默认原地换页），用户手动关过才写 '0'。
  PageAnimPref.load(
    compactStored: await prefs.readString(StorageKeys.pageAnim),
    wideStored: await prefs.readString(StorageKeys.pageAnimWide),
  );
  PageAnimPref.attachPersist(
    (isWide, value) => prefs.writeString(
      isWide ? StorageKeys.pageAnimWide : StorageKeys.pageAnim,
      value ? '1' : '0',
    ),
  );
  // 切歌联动：`view` 是语义快照（切歌 / 播放 / 损坏…才通知），进度不在里面。
  // 首次快照可能在 `restore()` 之前就发过了，所以下面还要手动挂一次。
  void syncLyricsTrack() => lyrics.attach(player.current);
  player.transport.view.addListener(syncLyricsTrack);

  // M2b T8：封面显示层。与歌词层同一条「json 客户端共用 + 目录分层」思路：
  //   * json 客户端复用 [httpClient]（iTunes / 维基的 JSON 查询）；
  //   * 图字节走独立的 [ImageBytesClientImpl]（懒建内核，测试装配不碰 socket）；
  //   * 在线封面落 `$dataDirectory/covers-net/`（与内嵌封面的 covers/ 并列，
  //     语义不同：内嵌是「文件里带的」，covers-net 是「联网找回来的」，都可
  //     随时删除重建）；
  //   * 持久索引用 React 版的裸键（cover-cache / artist-image.v1）。
  final cover =
      coverState ??
      CoverState(
        json: coverJsonClient ?? httpClient,
        bytes: coverBytesClient ?? ImageBytesClientImpl(),
        diskStore: CoverDiskStore(
          directory: coverCacheDirectory ?? '$dataDirectory/covers-net',
        ),
        artistImageDirectory:
            coverCacheDirectory ?? '$dataDirectory/covers-net',
        coverIndex: CoverIndexCache(prefs),
        artistIndex: ArtistIndexCache(prefs),
        sleep: prefetchDelay ?? _neverFireDelay(),
      );

  // 导入批次 / 冷启动的媒体预加载器。两个上游并行，各自按自己的节奏串行：
  // 封面 400ms、歌词 350ms（公共服务，不能因为「立即」就并行轰）。
  final lyricsPrefetch = LyricsPrefetch(
    matcher: lyricsSource,
    sleep: prefetchDelay ?? _neverFireDelay(),
  );
  final mediaRefresh = MediaRefreshState(
    library: library,
    cover: cover,
    matcher: lyricsSource,
    toasts: toasts,
    lyrics: lyrics,
    // 测试默认挂起在延时上；生产 main() 传 Future.delayed。
    sleep: prefetchDelay ?? _neverFireDelay(),
    isOnline: () => true,
  );
  if (mediaPrefetch) {
    // 导入一批：等标签 / 时长回填收敛后立即预取**这一批**，不等下一次启动。
    library.onTracksImported = (tracks) async {
      final items = <CoverPrefetchItem>[
        for (final track in tracks)
          if (track.cover.isEmpty)
            (
              title: track.title,
              artist: track.artist,
              duration: track.duration,
              trackId: track.id,
            ),
      ];
      await Future.wait<void>([
        cover.prefetchCovers(items),
        lyricsPrefetch.prefetch(
          tracks,
          currentId: player.current?.id,
          allowMissingDuration: true,
        ),
      ]);
      await library.persist();
      // 当前曲目可能就在这批里：素材落地后让歌词状态机重新读一遍。
      lyrics.attach(player.current);
    };
  }

  // 切歌联动（当前曲目在线匹配）：与 syncLyricsTrack 同一个事件源。
  void syncCoverTrack() {
    final track = player.current;
    if (track == null) return;
    cover.matchFor(
      (title: track.title, artist: track.artist, duration: track.duration),
      trackId: track.id,
      cover: track.cover,
    );
  }

  player.transport.view.addListener(syncCoverTrack);

  // 停止播放也要落一次盘，而且**当场落完**（终审 R2 + 它的残留）：
  // `stopPlayback` 清掉的是播放指针，而指针就是 prefs 那份 `currentId` 现场的
  // 真相。从暂停态按停止时内核状态本来就没变，一个驱动事件都不会发，
  // `PlayerState._onEvent` 一次盘也排不上，留下的就是停止前那个 currentId ——
  // 重启复活一首用户明明停掉的歌。
  //
  // 这里接的是 `flushPersist` 而不是 `schedulePersist`：后者排在 400ms 防抖之后，
  // 「停止 → 马上杀进程」就等于没停过（防抖对播放推进是省写盘，对停止是丢数据）。
  // transport 建在 player 之前，所以这条线只能建好之后接。
  transport.onStopped = player.flushPersist;

  // 播放中第一次拿到真实时长：补进曲目并落库（`TransportController` 那边只填
  // 「探针没赶上」的空缺，见 `onDurationLearned`）。探针 3 秒预算没赶上时，
  // 那一行原本会一直停在 `--:--`，播起来就该补上。
  transport.onDurationLearned = library.noteDurationLearned;

  // 先把音量 / 静音 / 模式读回来，再还原曲库。**这三样的权威都是 prefs**
  // （终审 R6：`LibraryState._restoreMode` 里 prefs 写过就用 prefs，档案那份
  // 只是兜底；音量 / 静音本来就只有 prefs 一个来源，见 §6.3 / §8）——
  // 从前这里写的是「存档里的模式是权威值，顺序反过来会被 prefs 里的旧值覆盖」，
  // 那句和实现正好相反，是 R6 落地时漏改的注释，别照它理解优先级。
  //
  // 那这条顺序还承重吗？承重，但承的是另一件事：restore 末尾会经
  // `onPlaylistChanged` 补推一次视图（`syncView`），prefs 还没读回来就推，
  // 首帧就会先按默认音量 / 列表循环发布一次、等 ready 再改一次，界面闪一下
  // 「没读过档」的样子。顺序对了，第一次发布就已经是现场值。
  await player.ready();
  await library.restore();
  // `view` 的首次快照可能在上面 addListener 之前就发过了，手动补挂一次，
  // 否则冷启动还原出来的当前曲目会一直挂着「没有歌词」。
  syncLyricsTrack();

  // 最近播放后还原（只读 prefs，失败也只是一份空历史），再按列表校正失效标记。
  // 最近播放后还原（只读 prefs，失败也只是一份空历史），再按列表校正失效标记。
  await recent.restore();
  await recent.refresh(library.tracks.map((track) => track.id).toSet());

  // M2b T8：启动后的后台预取。**必须等标签纠正/时长补探完成再发**
  //（player.tsx:582-584 的 tagsDone 对译）：否则拿反着的歌手/曲名去查，
  // 白跑一轮还写进缓存。`restore()` 末尾经 _flushAfterEnrichment 排了
  // rehydrateIncomplete，其 Future 在 LibraryState.enrichmentSettled 上；
  // 预取一律不阻塞启动（unawaited），但内部仍等 enrichment 落定。
  unawaited(() async {
    await library.enrichmentSettled;
    // 内嵌封面是文件自带的权威图，在线匹配抢不过它 —— 构造列表时就剔掉。
    final prefetchItems = <CoverPrefetchItem>[
      for (final track in library.playlist.tracks)
        if (track.cover.isEmpty)
          (
            title: track.title,
            artist: track.artist,
            duration: track.duration,
            trackId: track.id,
          ),
    ];
    if (mediaPrefetch) {
      // 封面 ∥ 歌词：两条上游互不相关，串行会让冷启动的图 / 词晚一倍到齐。
      await Future.wait<void>([
        cover.prefetchCovers(prefetchItems),
        lyricsPrefetch.prefetch(
          library.playlist.tracks,
          currentId: player.current?.id,
          allowMissingDuration: true,
        ),
      ]);
      lyrics.attach(player.current);
    } else {
      // 测试装配的旧行为：只跑封面预取，歌词走可注入接缝（默认 noop）。
      // 延时接缝默认永不完成，这条链在测试里停在第一首，不会留下 Timer。
      await cover.prefetchCovers(prefetchItems);
      await (lyricsPrefetchRun ?? _noopLyricsPrefetch)(
        library.playlist.tracks,
        currentId: player.current?.id,
      );
    }
    await library.persist();
  }());

  // 媒体会话最后挂：此时列表与当前曲目都已就位，首次快照就是真实状态。
  //
  // 但会话挂不上不许拖住启动：`activate()` 会抛（Android 没有 Activity 时
  // `NO_ACTIVITY`）、也可能卡在系统权限对话框上不返回，无限等下去 `runApp`
  // 就永远不跑。超时 / 异常一律当成「媒体会话不可用」—— 少一组系统控件，
  // 播放与界面照常；只记一次日志，不弹错误（用户没有可操作的东西）。
  // 通知封面与界面走同一套四级兜底：内嵌路径优先，其次在线匹配专辑图、
  // 歌手写真。从前这里只拿 `track.cover`（内嵌封面），在线图 / 写真存在
  // CoverState 内存表、不写回曲目，于是无内嵌封面的歌在通知栏只剩占位圆。
  //
  // 第四级（生成卡）不在这里解决：生成卡纯绘制、没有文件路径，得先栅格化
  // 成文件才谈得上 URI。那一步属于「平台侧把封面交给系统」的活儿，放在
  // [FlutterMediaSessionBridge] 里（见 flutter_media_session_bridge.dart
  // 的 `artwork`），所以这里的快照仍然只表达「有没有真封面」。
  final coordinator = MediaSessionCoordinator(
    bridge: bridge,
    transport: transport,
    artUriFor: (track) => cover.coverForDisplay(
      cover: track.cover,
      artist: track.artist,
      title: track.title,
      trackId: track.id,
    ),
  );
  try {
    await coordinator.attach().timeout(mediaSessionAttachTimeout);
  } catch (error) {
    debugPrint('media session unavailable: $error');
  }

  // 在线封面是异步命中的：表到货时 transport view 不会再发事件，通知栏
  // 不会自己刷新。封面显示层一通知就补推一次（coordinator 内部按指纹去重）。
  void syncMediaSessionCover() => coordinator.refresh();
  cover.addListener(syncMediaSessionCover);

  // 通知权限只查询、不申请（申请归 `activate()` 管，见文件头）：弹窗在 attach
  // 里发生，所以这里读到的是用户刚做出的选择。查询同样设上限、绝不抛。
  final granted =
      notificationGranted ??
      await _queryNotificationPermission(queryNotificationPermission);

  return AppBootstrap(
    prefs: prefs,
    repository: repository,
    library: library,
    player: player,
    recent: recent,
    toasts: toasts,
    mediaSession: coordinator,
    notificationGranted: granted,
    notificationPermission: () =>
        _queryNotificationPermission(queryNotificationPermission),
    durationProbe: probe,
    lyrics: lyrics,
    bilingual: bilingual,
    mediaRefresh: mediaRefresh,
    onLyricsViewChanged: syncLyricsTrack,
    lyricsPage: lyricsPage,
    cover: cover,
    onCoverViewChanged: syncCoverTrack,
    onCoverStateChanged: syncMediaSessionCover,
    theme: theme,
    spectrum: spectrum,
    onSpectrumViewChanged: syncSpectrumTrack,
    onSpectrumVisibilityChanged: syncSpectrumVisibility,
    sleepTimer: sleepTimer,
    screenAwake: screenAwake,
  );
}

/// 未注入歌词预取时（既有测试不关心它）的空实现：立即返回 0 条。
Future<int> Function(List<Track>, {String? currentId}) _noopLyricsPrefetch = (
  tracks, {
  currentId,
}) async => 0;

/// 测试装配的默认延时：一个永不完成的 Completer，`await` 它不会创建 Timer。
/// [LyricsState] 的两个 detached 回调会永远挂起，不会到点改状态、也不会让
/// `testWidgets` 收尾时报 pending Timer。生产由 `main()` 传入 [Future.delayed]。
Future<void> Function(Duration) _neverFireDelay() {
  final completer = Completer<void>();
  return (_) => completer.future;
}

/// 查询通知权限，失败 / 超时按 false（没有通知栏控制）处理，绝不抛出。
Future<bool> _queryNotificationPermission(
  Future<bool> Function()? query,
) async {
  try {
    return await (query ?? notificationPermissionGranted)().timeout(
      kNotificationQueryTimeout,
    );
  } catch (error) {
    debugPrint('notification permission query failed: $error');
    return false;
  }
}

/// 列表改动后的收尾：校正「最近播放」的失效标记，补推视图，并把两种
/// 「内核里还挂着已删曲目」的情况翻译成播放层动作。
///
/// [LibraryState] 只负责在改动后喊一声（[removedId] 是刚被删掉的 id）；做
/// 什么是装配层的事 —— 状态层不认识 [TransportController]。列表本身由两边
/// 共享（同一个 [Playlist] 实例），所以这里读 `transport.playlist` 就是最新
/// 列表。三档对应原版 `player.tsx` 的 `removeTrack` / `clearList`：
///   - 每次改动都按当前 id 集合校正「已失效」标记：只在启动跑一次的话，
///     删掉一首听过的歌之后面板仍显示它「在列表里」，点下去才提示（C2）；
///   - 删掉的正是内核里加载的那首：接续曲目接手播放（原版 `goTo` + autoplay）；
///   - 列表空了（清空或删空）：停播并卸载，否则通知栏会留一条指向不存在
///     文件的幽灵条目（原版 `player.stop()`）。
void Function({String? removedId}) _playlistChangeHandler(
  TransportController transport,
  RecentState recent,
) {
  return ({String? removedId}) {
    final playlist = transport.playlist;
    // 校正失效标记：store 的变化回调会把重绘喊到界面那边，这里不用等它。
    unawaited(recent.refresh(playlist.tracks.map((track) => track.id).toSet()));
    if (removedId != null &&
        removedId == transport.player.track?.id &&
        playlist.tracks.isNotEmpty) {
      final nextId = playlist.current?.id;
      if (nextId != null) {
        unawaited(transport.playTrack(nextId));
        return;
      }
    }
    // 什么都没加载（例如冷启动就是空列表）时不必去碰驱动
    if (playlist.tracks.isEmpty && transport.player.track != null) {
      unawaited(transport.stopPlayback());
      return;
    }
    transport.syncView();
  };
}
