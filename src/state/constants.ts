/**
 * constants.ts —— 与 vanilla 版同值的界面常量
 *
 * 单独抽出来是为了让组件层不必各自造轮子：快捷键步长、空态文案这些一旦分叉，
 * 两个版本的行为就会悄悄不一样。
 *
 * 键名与 vanilla 版**保持一致**：localStorage / IndexedDB 都按 origin 隔离，
 * dev server 在 :5173、vanilla 在 :8000，天然互不干扰；而 lyrics-source /
 * cover-source 里的缓存键也一样，万一以后同源部署还能直接共用已匹配的歌词与封面。
 */

export const STORAGE_KEYS = Object.freeze({
  playlist: 'playlist',
  currentId: 'currentId',
  mode: 'mode',
  volume: 'volume',
  muted: 'muted',
  /** 完整播放顺序（含本地曲目的 id），用于跨会话还原歌单顺序 */
  order: 'order',
  /** 歌词页右上角选中的波形样式 id */
  waveStyle: 'waveStyle',
  /** 波形是否带彩色；关掉只留歌词高亮色的亮度层次 */
  waveColored: 'waveColored',
  /** 歌词高亮色（空字符串 = 跟随主题默认） */
  lyricColor: 'lyricColor',
  /** 歌词字号缩放（百分比，100 = 默认大小；「T」面板里的字号滑杆） */
  lyricScale: 'lyricScale',
  /** 歌词字体 id（「T」面板里的字体那一排；default = 跟随界面字体） */
  lyricFont: 'lyricFont',
  /** 播放卡卡面透明度（0~100，越大越透） */
  cardTransparency: 'cardTransparency',
  /** 播放卡毛玻璃强度（0~100，越大越磨砂） */
  cardFrost: 'cardFrost',
  /** 睡眠定时器的截止时刻（时间戳 ms）；缺失 = 未启用 */
  sleepTimer: 'sleepTimer',
  /** 皮肤：classic（原版霓虹）/ sangmo（中国风：宣纸墨色 + 朱砂）/ kids（插画） */
  themeSkin: 'themeSkin',
  /** 明暗模式：system / light / dark */
  themeMode: 'themeMode',
  /** 主题色：mint / pink / blue */
  themeColor: 'themeColor',
  /** 老版本的单值主题键，只用于迁移读取 */
  theme: 'theme',
  /** 整页切换的圆形扩散动画，小屏档（<=899px）；false = 即时换页。缺省开 */
  pageAnim: 'pageAnim',
  /** 同一开关的大屏档（>=900px）；缺省开（只有用户手动关过才写 false） */
  pageAnimWide: 'pageAnimWide',
});

/** 方向键快进/快退步长（秒）。 */
export const SEEK_STEP = 5;

/** 方向键调节音量步长（0~1）。 */
export const VOLUME_STEP = 0.05;

/** 预读本地文件时长的超时（毫秒）。 */
export const DURATION_PROBE_TIMEOUT = 3000;

/**
 * 补探时长的超时（毫秒）。
 *
 * 第一趟 3 秒是「别让导入等」；可一批文件同时读、盘还在寻道、正在播的那首
 * 占着媒体线程时，3 秒就是探不出来 —— 那一行会永久停在 `--:--`。补探串行、
 * 预算放宽到 10 秒，把「这一趟没赶上」和「这个文件真没有时长」分开
 * （`duration.ts` 的 probeTrackDurationWithRetry）。
 */
export const DURATION_PROBE_RETRY_TIMEOUT = 10000;

/** 空态文案。 */
export const IDLE_TITLE = '未选择曲目';
export const IDLE_ARTIST = '从播放列表选一首开始';
export const APP_TITLE = '流光音乐 · Light Music Player';

/** 允许导入的音频扩展名。 */
export const AUDIO_EXTENSIONS = new Set([
  'mp3', 'wav', 'ogg', 'oga', 'opus', 'm4a', 'aac', 'flac', 'webm', 'weba', 'mp4',
]);

/** 歌词文件扩展名（只认 .lrc，避免普通 txt 被误当歌词）。 */
export const LYRICS_EXTENSIONS = new Set(['lrc']);
