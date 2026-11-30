// lib/cover/cover_sizes.dart
//
// 封面取图档位表 + 按源改写图片尺寸。纯函数、无 IO、无 Flutter 依赖。
//
// 对译 React 版 `src/lib/cover-sizes.js`（那边注释讲了「为什么要有这张表」的
// 背景，这里只记 Dart 侧的非显而易见点）。两份实现必须**逐字对齐**：同一档名、
// 同一数值、同一套 URL 改写规则。任何一边改了都要同步另一边，否则同一首歌在
// 两个端上会取到不同清晰度的图 —— 本项目的红线是像素级一致。
//
// 四个档位是**逻辑用途**，不是 CSS 像素：显示尺寸 × dpr 才是取图边长。
// 列表行 44 逻辑像素、dpr 3 → 132，取 thumb 160 不糊；主封面显示 300 左右、
// dpr 2 → 600，取 full 正好。
//
// 约定：**尺寸不进缓存键**。缓存索引键永远是「曲名|歌手|时长」（曲目身份），
// 落盘只存 full 一档，小档靠显示层降采样（本工程的 CoverThumb 用 cacheWidth，
// 见 ui/cover_thumb.dart:120-124）。若真要缓存多档，键应扩成 `曲目键@档位`，
// 不要往现有键里拼尺寸 —— 那会让 `light-music.cover-cache.v1` 里已有的条目失配。
//
// Dart 与 JS 的三处差异（照抄 JS 语义，别按 Dart 习惯「优化」）：
// * JS 的 `Number('')` 是 0、`Number('abc')` 是 NaN；Dart 的 `double.tryParse('')`
//   是 null，两者都归到「非法 → 默认档」，结果一致，所以这里用 tryParse 即可；
// * JS 正则的 `$1` 回引在 Dart 里不存在，`replaceAllMapped` 必须显式取
//   `match.group(n)`，且**缺失的组是 null 而不是空串**（扩展名和查询串都可能缺）；
// * JS 的 `String.prototype.replace` 只替换**第一处**（没有 g 标志），Dart 的
//   `replaceFirstMapped` 才对等 —— 网易云的 picUrl 有时会把同一段路径重复两次，
//   用 replaceAll 会把两处都改掉。

/// 取图档位（边长，像素）。名字对应用途，不叫 sm/md/lg。
///
/// **列表行用 [card] 不用 [thumb]**：本工程落盘是 600 一档、显示时靠 cacheWidth
/// 降采样，React 取 320 同样是「超采样后再缩」—— 两端在 44 逻辑像素的行内几乎
/// 看不出差别。取 160 就贴着 dpr 3 的 132px 需求走，反倒容易在亚像素对齐上显出
/// 锐度差，破了双端像素级一致的底线。[thumb] 留给「极端窄带 / 弱网」场景备用。
abstract final class CoverSizes {
  /// 列表行 / 最近播放行的弱网备用档（显示 40~56 逻辑像素，dpr 2 够用）。
  static const int thumb = 160;

  /// 封面卡片、抽屉、迷你播放器（显示 120~200 逻辑像素）。
  static const int card = 320;

  /// 播放页主封面、落盘默认档（显示 240~360 逻辑像素）。
  static const int full = 600;

  /// 灯箱、背景模糊底图（要撑满整屏）。
  static const int hero = 1000;

  /// 默认档：落盘与「没指定档位」的兜底都取它。
  static const int fallback = full;

  /// 允许的取图边长下界（再小就糊，不如让显示层缩放）。
  static const int min = 160;

  /// 允许的取图边长上界（iTunes 原图常见 600~3000，超过 1000 对 UI 无意义）。
  static const int max = 1000;

  /// 全部档位，按由小到大排列（设置页 / 测试遍历用）。
  static const List<int> all = <int>[thumb, card, full, hero];

  /// 档位名 → 边长（与 JS 的 `COVER_SIZES` 同名同值）。
  static const Map<String, int> byName = <String, int>{
    'thumb': thumb,
    'card': card,
    'full': full,
    'hero': hero,
  };

  /// 按场景取边长（与 JS 的 `coverSizeFor` 同语义，[saver] 见 [coverSizeFor]）。
  static int forScene(CoverScene scene, {bool saver = false}) {
    final base = scene.size;
    return saver && base > card ? card : base;
  }
}

/// 取图场景。与 JS 版 `coverSizeFor(scene, ...)` 的字符串档名一一对应：
/// [thumb] ↔ `'thumb'`、[card] ↔ `'card'`、[full] ↔ `'full'`、[hero] ↔ `'hero'`。
enum CoverScene {
  /// 列表行 / 最近播放行的弱网备用档。
  thumb(CoverSizes.thumb),

  /// 封面卡片、抽屉、迷你播放器；**省流量模式下的封顶档**。
  card(CoverSizes.card),

  /// 播放页主封面、落盘默认档。
  full(CoverSizes.full),

  /// 灯箱、背景模糊底图。
  hero(CoverSizes.hero);

  const CoverScene(this.size);

  /// 该场景的正常档位（未经 saver 封顶）。
  final int size;
}

/// 按场景取档位，**省流量模式下统一封顶到 card**。
///
/// 为什么封顶是 card（320）而不是 thumb（160）：320 在 44~56 逻辑像素的列表行上
/// 仍是超采样，与正常模式视觉几乎无差，但比 600 省七成流量；再压到 160 就会在
/// dpr 3 的设备上贴边，破掉双端像素级一致。省流量可以少传字节，不能降观感。
///
/// Dart 侧没有 `navigator.connection` 这种信号，[saver] **必须由调用方给**
///（来自设置项或网络层判定）；JS 侧省略时自动读 Network Information API。
int coverSizeFor(CoverScene scene, {bool saver = false}) =>
    CoverSizes.forScene(scene, saver: saver);

/// 把任意输入收敛成一个可用的取图边长。
///
/// `null` / 解析失败 / NaN / Infinity / ≤0 一律退回 [CoverSizes.fallback]；
/// 其余四舍五入后夹到 `[CoverSizes.min, CoverSizes.max]`。
int clampCoverSize(Object? value) {
  // num 覆盖 int / double；字符串走 tryParse。两步都失败就是 null。
  final double? number = value is num
      ? value.toDouble()
      : value is String
          ? double.tryParse(value)
          : null;
  if (number == null || !number.isFinite || number <= 0) {
    return CoverSizes.fallback;
  }
  final rounded = number.round();
  return rounded.clamp(CoverSizes.min, CoverSizes.max);
}

/// 封面来源。
enum CoverSourceKind {
  /// `*.music.126.net`（网易云）。
  netease,

  /// `y.gtimg.cn` 或 `y.qq.com/music/photo_new`（QQ 音乐）。
  qq,

  /// `*.mzstatic.com`（Apple 的图片 CDN）。
  itunes,

  /// 本地落盘地址、data URL、生成卡等：不吃尺寸参数。
  unknown,
}

/// 判断一张封面 URL 来自哪个源（只认域名/路径特征，不看参数）。
CoverSourceKind sourceOfCoverUrl(String url) {
  if (url.isEmpty) return CoverSourceKind.unknown;
  if (_neteaseHost.hasMatch(url) || _neteaseHostAlt.hasMatch(url)) {
    return CoverSourceKind.netease;
  }
  if (_qqHost.hasMatch(url) || _qqPath.hasMatch(url)) {
    return CoverSourceKind.qq;
  }
  if (_itunesHost.hasMatch(url) || _itunesHostAlt.hasMatch(url)) {
    return CoverSourceKind.itunes;
  }
  return CoverSourceKind.unknown;
}

final RegExp _neteaseHost = RegExp(r'music\.126\.net', caseSensitive: false);
final RegExp _neteaseHostAlt = RegExp(r'music\.163\.com', caseSensitive: false);
final RegExp _qqHost = RegExp(r'y\.gtimg\.cn', caseSensitive: false);
final RegExp _qqPath = RegExp(r'y\.qq\.com/music/photo_new', caseSensitive: false);
final RegExp _itunesHost = RegExp(r'mzstatic\.com', caseSensitive: false);
final RegExp _itunesHostAlt = RegExp(r'itunes\.apple\.com', caseSensitive: false);

/// iTunes 的尺寸段：`/600x600bb.jpg`（扩展名和查询串都可能缺）。
final RegExp _itunesSize = RegExp(
  r'/(\d+)x(\d+)bb(\.[A-Za-z0-9]+)?(\?[^#]*)?$',
);

/// QQ 音乐的尺寸段：`T002R300x300M000`（编号 1=歌手 2=专辑 3=歌单，必须保留）。
final RegExp _qqSize = RegExp(r'(T00[0-9])R\d+x\d+(M000)');

/// 按源把封面 URL 改写成指定边长。
///
/// * iTunes：`/100x100bb.jpg` → `/600x600bb.jpg`，扩展名原样保留；Apple CDN 对
///   超出原图尺寸的请求会**自动回落到实际最大图**，所以请求 1000 拿到 800 也正常。
/// * 网易云：`...jpg?param=300y300`，**宽高用字母 y 连接**（不是 x）。已有参数要
///   替换而不是叠两个（[rewriteNeteaseSize]）。
/// * QQ 音乐：`.../T002R300x300M000<albumMid>.jpg`，只改 `R` 后面的边长，`T00N`
///   前缀和 `M000` 后缀都要留着。
/// * 其它（本地落盘、data URL、未知主机）原样返回 —— 它们要么已是最好的图，
///   要么根本不吃尺寸参数。
///
/// [source] 省略时按域名自动识别；**已知来源时应当显式传入** —— 上游接口已经
/// 明确告诉过我们这是哪一家的图（例如 iTunes Search 的 `artworkUrl100`），
/// 显式指定就不受 CDN 域名变更、代理重写、测试假域名的影响。
///
/// 入参为空串时返回空串（与 JS 版一致，调用方无需再判一次）。
String coverUrlAt(
  String url, [
  int size = CoverSizes.fallback,
  CoverSourceKind? source,
]) {
  if (url.isEmpty) return '';
  final side = clampCoverSize(size);
  switch (source ?? sourceOfCoverUrl(url)) {
    case CoverSourceKind.itunes:
      return url.replaceFirstMapped(_itunesSize, (match) {
        // 缺失组是 null（不是空串）：扩展名 / 查询串都要按「可能没有」处理。
        final ext = match.group(3) ?? '';
        final query = match.group(4) ?? '';
        return '/${side}x${side}bb$ext$query';
      });
    case CoverSourceKind.netease:
      return _rewriteNeteaseSize(url, side);
    case CoverSourceKind.qq:
      return url.replaceFirstMapped(
        _qqSize,
        (match) => '${match.group(1)}R${side}x$side${match.group(2)}',
      );
    case CoverSourceKind.unknown:
      return url;
  }
}

/// 网易云图片地址的尺寸改写：`?param=<宽>y<高>`。
///
/// 单独抽出来是因为它要**拆查询串**：picUrl 上可能已经挂了别的参数
///（`?imageView&...`），直接拼 `?param=` 会造出第二个问号。这里保留其它参数、
/// 只替换/追加 param，并把它放在最前面（与网易云自己的前端一致，服务端不关心
/// 顺序）。`#` 片段原样保留在最后（偶见 picUrl 带 hash，不能吃）。
String _rewriteNeteaseSize(String url, int side) {
  final hashIndex = url.indexOf('#');
  final hash = hashIndex >= 0 ? url.substring(hashIndex) : '';
  final withoutHash = hashIndex >= 0 ? url.substring(0, hashIndex) : url;
  final queryIndex = withoutHash.indexOf('?');
  final base = queryIndex >= 0 ? withoutHash.substring(0, queryIndex) : withoutHash;
  final query = queryIndex >= 0 ? withoutHash.substring(queryIndex + 1) : '';
  final kept = query
      .split('&')
      .where((part) => part.isNotEmpty && !part.startsWith('param='))
      .toList();
  final param = 'param=${side}y$side';
  final merged = <String>[param, ...kept].join('&');
  return '$base?$merged$hash';
}
