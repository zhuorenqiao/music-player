/**
 * cover-sizes.js —— 封面取图档位表 + 按源改写图片尺寸（纯函数、无 IO）
 *
 * 为什么要有这张表：同一张封面在界面上有四种量级的用途，各自需要的像素数相差
 * 一个数量级。以前只有一个 600 档，列表里 44×44 的缩略图也去拉 600×600 的原图，
 * 一屏 12 行就是 12 张 600px —— 静态部署（没有 /api/cover 代理、走 JSONP 直连
 * mzstatic CDN）时这一下就是几百 KB 的流量和十几次解码。
 *
 * 四个档位是**逻辑用途**，不是 CSS 像素：显示尺寸 × 设备像素比才是取图边长。
 * 手机上 dpr 常见 2~3，44 逻辑像素的行内缩略图实际要 88~132 像素，取 160 档刚好
 * 不糊；播放卡片在 320~420 逻辑像素之间，取 320 档；主封面和灯箱才需要 600 以上。
 *
 * 与 flutter-app/lib/cover/cover_sizes.dart 是逐字对齐的两份实现（Dart 侧注释更细）：
 * 同一档名、同一数值、同一套 URL 改写规则，任何一边改了都必须同步另一边，
 * 否则双端在同一个界面上会取到不同清晰度的图 —— 这套项目的红线是像素级一致。
 *
 * 约定：**尺寸不进缓存键**。缓存索引键永远是「曲名|歌手|时长」（曲目身份），
 * 落盘只存 full 一档，小档靠显示层降采样（Flutter 的 cacheWidth / 浏览器解码）。
 * 若哪天真的要缓存多档，键应扩成 `曲目键@档位`，不要往现有键里拼尺寸 ——
 * 那会让 `light-music.cover-cache.v1` 里已经存在的条目全部失配。
 */

/**
 * 取图档位（边长，像素）。名字对应用途，不叫 sm/md/lg。
 *
 * **列表行用 card 不用 thumb**：Flutter 侧落盘是 600 一档、显示时靠 cacheWidth
 * 降采样，React 取 320 同样是「超采样后再缩」—— 两端在 44 逻辑像素上行内几乎
 * 看不出差别。取 160 就贴着 dpr 3 的 132px 需求走，反倒容易在亚像素对齐上显出
 * 锐度差，破了双端像素级一致的底线。thumb 留给「极端窄带 / 弱网」场景备用。
 * @type {{thumb: number, card: number, full: number, hero: number}}
 */
export const COVER_SIZES = Object.freeze({
  /** 列表行 / 最近播放行的弱网备用档（显示 40~56 逻辑像素，dpr 2 够用）。 */
  thumb: 160,
  /** 封面卡片、抽屉、迷你播放器（显示 120~200 逻辑像素）。 */
  card: 320,
  /** 播放页主封面、落盘默认档（显示 240~360 逻辑像素）。 */
  full: 600,
  /** 灯箱、背景模糊底图（要撑满整屏）。 */
  hero: 1000,
});

/** 默认档：落盘与「没指定档位」的兜底都取它。 */
export const DEFAULT_COVER_SIZE = COVER_SIZES.full;

/** 允许的取图边长下界（再小就糊，不如让显示层缩放）。 */
export const COVER_SIZE_MIN = 160;

/** 允许的取图边长上界（iTunes 原图常见 600~3000，超过 1000 对 UI 无意义）。 */
export const COVER_SIZE_MAX = 1000;

/**
 * 是否处于「省流量」模式（弱网 / 用户开了数据节省）。
 *
 * 只用**浏览器已暴露的信号**，不做任何探测请求、不引入依赖：
 * - `navigator.connection.saveData === true` —— 用户/系统明确要求省流量，最可信；
 * - `effectiveType` 为 `slow-2g` / `2g` / `3g` —— 弱网。
 *
 * Safari 目前不实现 Network Information API，此时一律返回 false（按正常画质），
 * 这是**渐进增强**：判断不出来就走默认，不能因为探测不到就把画质降了。
 * @returns {boolean}
 */
export function isCoverSaverMode() {
  if (typeof navigator === 'undefined') {
    return false;
  }
  const connection =
    navigator.connection || navigator.mozConnection || navigator.webkitConnection;
  if (!connection) {
    return false;
  }
  if (connection.saveData === true) {
    return true;
  }
  const type = typeof connection.effectiveType === 'string' ? connection.effectiveType : '';
  return type === 'slow-2g' || type === '2g' || type === '3g';
}

/**
 * 按场景取档位，**省流量模式下统一封顶到 card**。
 *
 * 为什么封顶是 card（320）而不是 thumb（160）：320 在 44~56 逻辑像素的列表行上
 * 仍是超采样，与正常模式视觉几乎无差，但比 600 省七成流量；再压到 160 就会在
 * dpr 3 的设备上贴边，破掉双端像素级一致。省流量可以少传字节，不能降观感。
 * @param {'thumb'|'card'|'full'|'hero'} scene 场景
 * @param {{saver?: boolean}} [options] saver 省略时按 [isCoverSaverMode] 自动判定
 * @returns {number} 取图边长
 */
export function coverSizeFor(scene, options = {}) {
  const base = COVER_SIZES[scene] ?? DEFAULT_COVER_SIZE;
  const saver = options.saver ?? isCoverSaverMode();
  return saver ? Math.min(base, COVER_SIZES.card) : base;
}

/**
 * 把任意输入收敛成一个可用的取图边长。
 * 非数字 / NaN / Infinity / ≤0 一律退回 [DEFAULT_COVER_SIZE]；
 * 其余四舍五入后夹到 [COVER_SIZE_MIN, COVER_SIZE_MAX]。
 * @param {unknown} value 期望的边长
 * @returns {number} 整数边长
 */
export function clampCoverSize(value) {
  const number = typeof value === 'number' ? value : Number(value);
  if (!Number.isFinite(number) || number <= 0) {
    return DEFAULT_COVER_SIZE;
  }
  return Math.min(COVER_SIZE_MAX, Math.max(COVER_SIZE_MIN, Math.round(number)));
}

/**
 * 判断一张封面 URL 来自哪个源。
 *
 * 只认域名/路径特征，不看参数 —— 三个源的图片 CDN 各自独立，不会混淆：
 * - 网易云：`p1.music.126.net` 这类 `*.music.126.net`；
 * - QQ 音乐：`y.gtimg.cn`（图片 CDN）或 `y.qq.com/music/photo_new`（同一批图）；
 * - iTunes：`*.mzstatic.com`（Apple 的图片 CDN，`is1-ssl.mzstatic.com` 等）。
 * @param {string} url 图片地址
 * @returns {'netease'|'qq'|'itunes'|'unknown'}
 */
export function sourceOfCoverUrl(url) {
  const text = typeof url === 'string' ? url : '';
  if (!text) {
    return 'unknown';
  }
  if (/music\.126\.net/i.test(text) || /music\.163\.com/i.test(text)) {
    return 'netease';
  }
  if (/y\.gtimg\.cn/i.test(text) || /y\.qq\.com\/music\/photo_new/i.test(text)) {
    return 'qq';
  }
  if (/mzstatic\.com/i.test(text) || /itunes\.apple\.com/i.test(text)) {
    return 'itunes';
  }
  return 'unknown';
}

/**
 * 按源把封面 URL 改写成指定边长。
 *
 * 三个源的尺寸表达方式完全不同，改错一个字符就是 404：
 * - iTunes：`.../100x100bb.jpg` → `.../600x600bb.jpg`。后缀是 `<边长>x<边长>bb.<扩展名>`，
 *   扩展名要原样保留（jpg/png/webp 都有）；Apple CDN 对超出原图尺寸的请求会**自动
 *   回落到实际最大图**，所以请求 1000 拿到 800 也是正常的。
 * - 网易云：`...jpg?param=300y300`，**宽高用字母 y 连接**（不是 x）。原图不带这个
 *   参数，直接追加即可；已有参数要替换而不是叠两个。
 * - QQ 音乐：`.../T002R300x300M000<albumMid>.jpg`，`T001` 是歌手图、`T002` 是专辑图、
 *   `T003` 是歌单图，**前缀的编号必须保留**，只改 `R` 后面的边长。
 *
 * [source] 省略时按域名自动识别；**已知来源时应当显式传入** —— 上游接口明确告诉过
 * 我们这是哪一家的图（例如 iTunes Search 的 `artworkUrl100`），显式指定就不受
 * CDN 域名变更、代理重写、测试假域名的影响。
 *
 * 本地落盘地址（`/api/cover/img?id=`、`file://` 路径、data URL）与未知源一律原样返回 ——
 * 它们要么已经是最好的图，要么根本不吃尺寸参数。
 * @param {string} url 原始图片地址
 * @param {number} [size] 期望边长，默认 [DEFAULT_COVER_SIZE]
 * @param {'itunes'|'netease'|'qq'|'unknown'} [source] 图片源，省略时按域名判定
 * @returns {string} 改写后的地址；入参不是非空字符串时返回空串
 */
export function coverUrlAt(url, size = DEFAULT_COVER_SIZE, source) {
  if (typeof url !== 'string' || !url) {
    return '';
  }
  const side = clampCoverSize(size);
  switch (source ?? sourceOfCoverUrl(url)) {
    case 'itunes':
      // `$3` 是扩展名（含点），`$4` 是可能存在的查询串：两者都要留着。
      return url.replace(
        /\/(\d+)x(\d+)bb(\.[A-Za-z0-9]+)(\?[^#]*)?$/,
        (_match, _width, _height, ext, query) => `/${side}x${side}bb${ext}${query ?? ''}`,
      );
    case 'netease':
      return rewriteNeteaseSize(url, side);
    case 'qq':
      return url.replace(
        /(T00[0-9])R\d+x\d+(M000)/,
        (_match, prefix, mid) => `${prefix}R${side}x${side}${mid}`,
      );
    default:
      return url;
  }
}

/**
 * 网易云图片地址的尺寸改写：`?param=<宽>y<高>`。
 *
 * 单独抽出来是因为它要**拆查询串**：picUrl 上可能已经挂了别的参数（`?imageView&...`），
 * 直接拼 `?param=` 会造出第二个问号。这里保留其它参数、只替换/追加 param，
 * 并把它放在最前面（与网易云自己的前端一致，服务端不关心顺序）。
 * @param {string} url 原始地址
 * @param {number} side 边长
 * @returns {string}
 */
function rewriteNeteaseSize(url, side) {
  const hashIndex = url.indexOf('#');
  const hash = hashIndex >= 0 ? url.slice(hashIndex) : '';
  const withoutHash = hashIndex >= 0 ? url.slice(0, hashIndex) : url;
  const queryIndex = withoutHash.indexOf('?');
  const base = queryIndex >= 0 ? withoutHash.slice(0, queryIndex) : withoutHash;
  const query = queryIndex >= 0 ? withoutHash.slice(queryIndex + 1) : '';
  const kept = query
    .split('&')
    .filter((part) => part && !/^param=/.test(part));
  const param = `param=${side}y${side}`;
  const merged = [param, ...kept].join('&');
  return `${base}?${merged}${hash}`;
}
