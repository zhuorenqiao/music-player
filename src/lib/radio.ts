/**
 * lib/radio.ts —— 电台目录：模型 + 分组 + 精选台表
 *
 * 与 Flutter `lib/radio/radio_station.dart` **逐条同源**（id / 台名 / 频率 / 城市 /
 * 分类 / 简介 / 流地址 / 视觉种子一一对应），改一处必须改另一处 —— 两端 UI 要像素级
 * 一致，目录要是各写一份，分组计数与顺序迟早对不上。
 *
 * 选台口径（2026-11-27 扩表）：
 *   * 只收直连音频流（http(s) 的 mp3 / aac），不收 m3u8 —— Chrome 桌面原生不支持
 *     HLS，双端共用一套地址才能保证「点一下就出声」；
 *   * 每条地址都实测过 200 + `audio/mpeg`（`curl -m 3 -o NUL -w "%{http_code}|%{content_type}"`），
 *     本轮把 81 条候选一次跑完，死链直接剔除 —— 原先的长沙 FM88.6、听云相声台
 *     两条已经 404，这一版已换掉 / 撤下；
 *   * 台名与所属城市按蜻蜓 FM 公开接口 `https://rapi.qingting.fm/channels/{id}`
 *     的 title / region 校正，不再凭印象写（原先有 5 台的台名与实际频道对不上）；
 *   * 频率只写接口简介里明确出现过的，宁可留空也不猜 —— 卡片上少一行数字，
 *     好过写错一个兆赫。
 *
 * 分类按五个抽屉走：传统 FM 分「音乐台 / 交通台 / 新闻台 / 文艺台」，
 * 网络台与播客归「网络电台」。
 */

export type RadioCategory = 'music' | 'traffic' | 'news' | 'arts' | 'net';

export interface RadioStation {
  /** 稳定 id（React key / 播放态判定都靠它，别跟着台名改） */
  id: string;
  name: string;
  /** 频率 / 频道号；网络台没有频率时为空串 */
  freq: string;
  /** 城市，或内容类型（如「故事 · 播客」） */
  city: string;
  /** 角标：FM / 网络台 / 播客 */
  kind: string;
  category: RadioCategory;
  /** 直播流地址（mp3 / aac 直连） */
  streamUrl: string;
  /** 视觉种子 0~1：同分类的卡面靠它错开环心与波段相位 */
  seed: number;
  /** 一句话简介：大播放卡第三行，写这台「是什么味道」，不写广告 */
  intro: string;
}

/** 一个分类页签：短名（页签上）、长名（播放卡里写「所属分类」）、英文角标。 */
export interface RadioTab {
  id: RadioCategory;
  /** 页签上的短名：音乐台 / 交通台 / 新闻台 / 文艺台 / 网络电台 */
  label: string;
  /** 播放卡里那行小字：传统 FM · 音乐台 */
  section: string;
  /** 卡片右上角的英文角标：MUSIC / TRAFFIC / NEWS / ARTS / PODCAST */
  en: string;
}

export const RADIO_TABS: RadioTab[] = [
  { id: 'music', label: '音乐台', section: '传统 FM · 音乐台', en: 'MUSIC' },
  { id: 'traffic', label: '交通台', section: '传统 FM · 交通台', en: 'TRAFFIC' },
  { id: 'news', label: '新闻台', section: '传统 FM · 新闻台', en: 'NEWS' },
  { id: 'arts', label: '文艺台', section: '传统 FM · 文艺曲艺', en: 'ARTS' },
  { id: 'net', label: '网络电台', section: '网络电台 / 播客', en: 'PODCAST' },
];

/** 分类 → 页签元数据（播放卡写「所属分类」时用）。 */
export function radioTabOf(category: RadioCategory): RadioTab {
  return RADIO_TABS.find((tab) => tab.id === category) ?? RADIO_TABS[0];
}

/** 该分类下的台表（页签切换时用，顺序与目录一致）。 */
export function radioStationsOf(category: RadioCategory): RadioStation[] {
  return RADIO_STATIONS.filter((station) => station.category === category);
}

/**
 * 问候语：按本地时间分档。与 Flutter `radioGreeting` 的阈值逐条一致
 * （两端同一时刻必须显示同一句，否则并排一比就露馅）。
 */
export function radioGreeting(hour: number = new Date().getHours()): string {
  if (hour >= 5 && hour < 11) return '早上好';
  if (hour >= 11 && hour < 13) return '中午好';
  if (hour >= 13 && hour < 18) return '下午好';
  if (hour >= 18 && hour < 23) return '晚上好';
  return '夜深了';
}

/** 副标题：有频率时「FM97.4 · 北京」，没有时只写城市。 */
export function radioDetail(station: RadioStation): string {
  return station.freq ? `${station.freq} · ${station.city}` : station.city;
}

/** 精选台表。顺序即界面顺序：每一类里越靠前越是常听的头部台。 */
export const RADIO_STATIONS: RadioStation[] = [
  // ---- 传统 FM · 音乐台 ----
  { id: 'fm-beijing-music', name: '北京音乐广播', freq: 'FM97.4', city: '北京', kind: 'FM', category: 'music', streamUrl: 'https://lhttp.qtfm.cn/live/332/64k.mp3', seed: 0.12, intro: '北京上空收听率最高的综合音乐台' },
  { id: 'fm-shanghai-101', name: '上海动感101', freq: 'FM101.7', city: '上海', kind: 'FM', category: 'music', streamUrl: 'https://lhttp.qingting.fm/live/274/64k.mp3', seed: 0.28, intro: '《东方风云榜》新歌的首播地' },
  { id: 'fm-shanghai-1037', name: '上海流行音乐LoveRadio', freq: 'FM103.7', city: '上海', kind: 'FM', category: 'music', streamUrl: 'https://lhttp.qtfm.cn/live/273/64k.mp3', seed: 0.6, intro: '103.7 的慢生活流行乐' },
  { id: 'fm-guangdong-music', name: '广东音乐之声', freq: 'FM99.3', city: '广州', kind: 'FM', category: 'music', streamUrl: 'https://lhttp.qtfm.cn/live/1260/64k.mp3', seed: 0.44, intro: '华南高品味的专业音乐电台' },
  { id: 'fm-jiangsu-classic', name: '江苏经典流行音乐', freq: '', city: '南京', kind: 'FM', category: 'music', streamUrl: 'https://lhttp.qtfm.cn/live/4938/64k.mp3', seed: 0.76, intro: '把经典流行唱成日常' },
  { id: 'fm-hebei-music', name: '河北音乐广播', freq: '', city: '石家庄', kind: 'FM', category: 'music', streamUrl: 'https://lhttp.qingting.fm/live/1649/64k.mp3', seed: 0.22, intro: '先进、健康、流行、时尚' },
  { id: 'fm-zhejiang-music', name: '浙江音乐调频', freq: '', city: '杭州', kind: 'FM', category: 'music', streamUrl: 'https://lhttp.qtfm.cn/live/4866/64k.mp3', seed: 0.35, intro: '动听 968，浙江唯一的省级音乐台' },
  { id: 'fm-nanjing-music', name: '南京音乐广播', freq: 'FM105.8', city: '南京', kind: 'FM', category: 'music', streamUrl: 'https://lhttp.qingting.fm/live/4963/64k.mp3', seed: 0.48, intro: '当代流行经典，兼带早晚高峰路况' },
  { id: 'fm-shenzhen-971', name: '深圳飞扬971', freq: '', city: '深圳', kind: 'FM', category: 'music', streamUrl: 'https://lhttp.qtfm.cn/live/1271/64k.mp3', seed: 0.63, intro: '深圳人的城市音乐台' },
  { id: 'fm-harbin-music', name: '哈尔滨音乐广播', freq: '', city: '哈尔滨', kind: 'FM', category: 'music', streamUrl: 'https://lhttp.qingting.fm/live/839/64k.mp3', seed: 0.07, intro: '冰城上空的一整夜旋律' },
  { id: 'fm-suzhou-music', name: '苏州音乐广播', freq: 'FM102.8', city: '苏州', kind: 'FM', category: 'music', streamUrl: 'https://lhttp.qtfm.cn/live/2803/64k.mp3', seed: 0.58, intro: '自在 1028，江南予我四季' },
  { id: 'fm-xiamen-music', name: '厦门音乐广播', freq: '', city: '厦门', kind: 'FM', category: 'music', streamUrl: 'https://lhttp.qtfm.cn/live/1739/64k.mp3', seed: 0.72, intro: '福建第一家 24 小时音乐台' },
  { id: 'fm-sichuan-music', name: '四川岷江音乐广播', freq: 'FM95.5', city: '成都', kind: 'FM', category: 'music', streamUrl: 'https://lhttp.qtfm.cn/live/1110/64k.mp3', seed: 0.2, intro: '选择经典，追求品质' },
  { id: 'fm-shandong-classic', name: '山东经典音乐广播', freq: '', city: '济南', kind: 'FM', category: 'music', streamUrl: 'https://lhttp.qtfm.cn/live/20240/64k.mp3', seed: 0.41, intro: '齐鲁上空的经典旋律' },
  { id: 'fm-shanxi-music', name: '山西音乐广播', freq: 'FM940', city: '太原', kind: 'FM', category: 'music', streamUrl: 'https://lhttp.qtfm.cn/live/4932/64k.mp3', seed: 0.86, intro: '全天 24 小时的经典老歌' },
  { id: 'fm-changsha-1017', name: '长沙城市之声', freq: 'FM101.7', city: '长沙', kind: 'FM', category: 'music', streamUrl: 'https://lhttp.qtfm.cn/live/4237/64k.mp3', seed: 0.52, intro: '长沙城里的音乐与生活' },

  // ---- 传统 FM · 交通台 ----
  { id: 'fm-beijing-traffic', name: '北京交通广播', freq: 'FM103.9', city: '北京', kind: 'FM', category: 'traffic', streamUrl: 'https://lhttp.qtfm.cn/live/336/64k.mp3', seed: 0.16, intro: '整点路况、半点播报，重要信息随时插播' },
  { id: 'fm-shanghai-traffic', name: '上海交通广播', freq: 'FM105.7', city: '上海', kind: 'FM', category: 'traffic', streamUrl: 'https://lhttp.qtfm.cn/live/266/64k.mp3', seed: 0.29, intro: '中国第一家交通广播，上海的应急广播' },
  { id: 'fm-guangdong-traffic', name: '广东交通之声', freq: '', city: '广州', kind: 'FM', category: 'traffic', streamUrl: 'https://lhttp.qtfm.cn/live/1262/64k.mp3', seed: 0.32, intro: '羊城交通台，华南影响力最大的交通频道' },
  { id: 'fm-zhejiang-traffic', name: '浙江交通之声', freq: 'FM93', city: '杭州', kind: 'FM', category: 'traffic', streamUrl: 'https://lhttp.qtfm.cn/live/4522/64k.mp3', seed: 0.45, intro: '全省收听率第一的交通台' },
  { id: 'fm-jiangsu-traffic', name: '江苏交通广播', freq: '', city: '南京', kind: 'FM', category: 'traffic', streamUrl: 'https://lhttp.qtfm.cn/live/4054/64k.mp3', seed: 0.61, intro: '江苏应急广播，唯一同频覆盖全省' },
  { id: 'fm-heilongjiang-traffic', name: '黑龙江交通广播', freq: '', city: '哈尔滨', kind: 'FM', category: 'traffic', streamUrl: 'https://lhttp.qtfm.cn/live/4973/64k.mp3', seed: 0.74, intro: '服务出行，关注民生，播种温暖' },
  { id: 'fm-liaoning-traffic', name: '辽宁交通广播', freq: 'FM97.5', city: '沈阳', kind: 'FM', category: 'traffic', streamUrl: 'https://lhttp.qtfm.cn/live/20025/64k.mp3', seed: 0.05, intro: '开车就听 97.5' },
  { id: 'fm-guangzhou-traffic', name: '广州交通广播', freq: 'FM106.1', city: '广州', kind: 'FM', category: 'traffic', streamUrl: 'https://lhttp.qtfm.cn/live/4955/64k.mp3', seed: 0.19, intro: '广州路面上的第一手消息' },
  { id: 'fm-sichuan-traffic', name: '四川交通广播', freq: 'FM101.7', city: '成都', kind: 'FM', category: 'traffic', streamUrl: 'https://lhttp.qtfm.cn/live/4886/64k.mp3', seed: 0.24, intro: '为美好生活加速度' },
  { id: 'fm-hunan-traffic', name: '湖南交通频道', freq: '', city: '长沙', kind: 'FM', category: 'traffic', streamUrl: 'https://lhttp.qtfm.cn/live/4879/64k.mp3', seed: 0.37, intro: '爱心广播，平安调频' },
  { id: 'fm-chongqing-traffic', name: '重庆交通广播', freq: 'FM95.5', city: '重庆', kind: 'FM', category: 'traffic', streamUrl: 'https://lhttp.qtfm.cn/live/1500/64k.mp3', seed: 0.5, intro: '山城唯一一套专业交通台' },
  { id: 'fm-shaanxi-traffic', name: '陕西交通广播', freq: 'FM91.6', city: '西安', kind: 'FM', category: 'traffic', streamUrl: 'https://lhttp.qtfm.cn/live/1601/64k.mp3', seed: 0.64, intro: '交通 91.6，步步领先' },
  { id: 'fm-hangzhou-traffic', name: '杭州交通91.8', freq: '', city: '杭州', kind: 'FM', category: 'traffic', streamUrl: 'https://lhttp.qtfm.cn/live/1133/64k.mp3', seed: 0.8, intro: '打开就关不掉的城市交通台' },
  { id: 'fm-zhengzhou-traffic', name: '郑州交通广播', freq: '', city: '郑州', kind: 'FM', category: 'traffic', streamUrl: 'https://lhttp.qtfm.cn/live/1211/64k.mp3', seed: 0.88, intro: '路况、汽车与生活资讯' },
  { id: 'fm-harbin-traffic', name: '哈尔滨交通广播', freq: '', city: '哈尔滨', kind: 'FM', category: 'traffic', streamUrl: 'https://lhttp.qtfm.cn/live/838/64k.mp3', seed: 0.11, intro: '冰城路上的老朋友' },
  { id: 'fm-shenyang-traffic', name: '沈阳交通广播', freq: 'FM98.6', city: '沈阳', kind: 'FM', category: 'traffic', streamUrl: 'https://lhttp.qtfm.cn/live/1101/64k.mp3', seed: 0.55, intro: '986 路上好朋友' },
  { id: 'fm-ningbo-traffic', name: '宁波交通广播', freq: '', city: '宁波', kind: 'FM', category: 'traffic', streamUrl: 'https://lhttp.qtfm.cn/live/1140/64k.mp3', seed: 0.68, intro: '宁波市政府授牌的应急广播' },
  { id: 'fm-guangxi-930', name: '广西私家车930', freq: '', city: '南宁', kind: 'FM', category: 'traffic', streamUrl: 'https://lhttp.qingting.fm/live/1756/64k.mp3', seed: 0.4, intro: '广西车载收听第一品牌' },

  // ---- 传统 FM · 新闻台 ----
  { id: 'fm-beijing-news', name: '北京新闻广播', freq: 'FM94.5', city: '北京', kind: 'FM', category: 'news', streamUrl: 'https://lhttp.qtfm.cn/live/339/64k.mp3', seed: 0.14, intro: '新闻打底、脱口秀收尾的都市频率' },
  { id: 'fm-shanghai-news', name: '上海新闻广播', freq: '', city: '上海', kind: 'FM', category: 'news', streamUrl: 'https://lhttp.qingting.fm/live/270/64k.mp3', seed: 0.27, intro: '全球视野，上海观点' },
  { id: 'fm-guangdong-news', name: '广东新闻广播', freq: '', city: '广州', kind: 'FM', category: 'news', streamUrl: 'https://lhttp.qtfm.cn/live/1254/64k.mp3', seed: 0.39, intro: '南中国天空中最有力量的声音' },
  { id: 'fm-jiangsu-news', name: '江苏新闻广播', freq: '', city: '南京', kind: 'FM', category: 'news', streamUrl: 'https://lhttp.qtfm.cn/live/4944/64k.mp3', seed: 0.53, intro: '第一时间向世界报道江苏' },
  { id: 'fm-zhejiang-voice', name: '浙江之声', freq: '', city: '杭州', kind: 'FM', category: 'news', streamUrl: 'https://lhttp.qtfm.cn/live/4518/64k.mp3', seed: 0.66, intro: '浙江省委省政府指定的权威发布平台' },
  { id: 'fm-hubei-voice', name: '湖北之声', freq: 'FM104.6', city: '武汉', kind: 'FM', category: 'news', streamUrl: 'https://lhttp.qingting.fm/live/1303/64k.mp3', seed: 0.02, intro: '直播湖北，评说天下' },
  { id: 'fm-shenzhen-898', name: '深圳先锋898', freq: '', city: '深圳', kind: 'FM', category: 'news', streamUrl: 'https://lhttp.qtfm.cn/live/1270/64k.mp3', seed: 0.17, intro: '新闻先锋、财经先锋、体育先锋' },
  { id: 'fm-shandong-news', name: '山东综合广播', freq: '', city: '济南', kind: 'FM', category: 'news', streamUrl: 'https://lhttp.qtfm.cn/live/20234/64k.mp3', seed: 0.31, intro: '根植齐鲁，聆听世界' },
  { id: 'fm-chongqing-voice', name: '重庆之声', freq: '', city: '重庆', kind: 'FM', category: 'news', streamUrl: 'https://lhttp.qingting.fm/live/1498/64k.mp3', seed: 0.46, intro: '我们是这座城市的声音' },
  { id: 'fm-zhengzhou-news', name: '郑州新闻广播', freq: '', city: '郑州', kind: 'FM', category: 'news', streamUrl: 'https://lhttp.qtfm.cn/live/1220/64k.mp3', seed: 0.6, intro: '热线谈话是招牌，中原市占第一' },
  { id: 'fm-sichuan-news', name: '四川新闻广播', freq: 'FM106.1', city: '成都', kind: 'FM', category: 'news', streamUrl: 'https://lhttp.qtfm.cn/live/4906/64k.mp3', seed: 0.75, intro: '新无止境，闻达天下' },
  { id: 'fm-guangzhou-news', name: '广州新闻电台', freq: 'FM96.2', city: '广州', kind: 'FM', category: 'news', streamUrl: 'https://lhttp.qtfm.cn/live/4848/64k.mp3', seed: 0.83, intro: '中国第一家 24 小时播出的省会电台' },
  { id: 'fm-qingdao-news', name: '青岛新闻广播', freq: '', city: '青岛', kind: 'FM', category: 'news', streamUrl: 'https://lhttp.qtfm.cn/live/1673/64k.mp3', seed: 0.9, intro: '记录时代，传播青岛' },
  { id: 'fm-shaanxi-news', name: '陕西新闻广播', freq: '', city: '西安', kind: 'FM', category: 'news', streamUrl: 'https://lhttp.qtfm.cn/live/1600/64k.mp3', seed: 0.09, intro: '追求一流电台的品格与气度' },

  // ---- 传统 FM · 文艺台（戏曲 / 故事 / 亲子）----
  { id: 'fm-beijing-arts', name: '北京文艺广播', freq: 'FM87.6', city: '北京', kind: 'FM', category: 'arts', streamUrl: 'https://lhttp.qtfm.cn/live/333/64k.mp3', seed: 0.13, intro: '娱乐调频 87.6，市占率北京第二' },
  { id: 'fm-shanghai-opera', name: '上海戏曲广播', freq: '', city: '上海', kind: 'FM', category: 'arts', streamUrl: 'https://lhttp.qtfm.cn/live/269/64k.mp3', seed: 0.26, intro: '五十年的老品牌都留在这里' },
  { id: 'fm-suzhou-opera', name: '苏州戏曲广播', freq: '', city: '苏州', kind: 'FM', category: 'arts', streamUrl: 'https://lhttp.qtfm.cn/live/20211622/64k.mp3', seed: 0.38, intro: '越剧、昆曲、评弹的空中戏院' },
  { id: 'fm-anhui-opera', name: '安徽戏曲广播', freq: 'FM99.5', city: '合肥', kind: 'FM', category: 'arts', streamUrl: 'https://lhttp.qtfm.cn/live/1952/64k.mp3', seed: 0.51, intro: '黄梅戏的第一现场' },
  { id: 'fm-chaozhou-opera', name: '潮州戏曲广播', freq: 'FM103.1', city: '潮州', kind: 'FM', category: 'arts', streamUrl: 'https://lhttp.qtfm.cn/live/4595/64k.mp3', seed: 0.62, intro: '广东第一家戏曲频率，潮剧为主线' },
  { id: 'net-yueju', name: '听 · 越剧', freq: '', city: '戏曲 · 网络台', kind: '网络台', category: 'arts', streamUrl: 'https://lhttp.qtfm.cn/live/20500178/64k.mp3', seed: 0.77, intro: '好戏听过瘾，经典越剧全天连播' },
  { id: 'fm-jinan-story', name: '济南故事广播', freq: 'FM104.3', city: '济南', kind: 'FM', category: 'arts', streamUrl: 'https://lhttp.qtfm.cn/live/1672/64k.mp3', seed: 0.04, intro: '104.3，故事在耳边' },
  { id: 'fm-jiangsu-story', name: '江苏故事广播', freq: 'FM104.9', city: '南京', kind: 'FM', category: 'arts', streamUrl: 'https://lhttp.qtfm.cn/live/20012/64k.mp3', seed: 0.18, intro: '纪实、情感、悬疑，演播与评书' },
  { id: 'fm-harbin-arts', name: '哈尔滨文艺广播', freq: 'FM98.4', city: '哈尔滨', kind: 'FM', category: 'arts', streamUrl: 'https://lhttp.qtfm.cn/live/20083/64k.mp3', seed: 0.33, intro: '东北最有影响力的文艺频率' },
  { id: 'fm-shanxi-arts', name: '山西文艺广播', freq: 'FM101.5', city: '太原', kind: 'FM', category: 'arts', streamUrl: 'https://lhttp.qingting.fm/live/20485/64k.mp3', seed: 0.47, intro: '名牌节目最多，黄金搭档最火' },
  { id: 'fm-suzhou-kids', name: '苏州儿童广播', freq: '', city: '苏州', kind: 'FM', category: 'arts', streamUrl: 'https://lhttp-hw.qtfm.cn/live/2807/64k.mp3', seed: 0.59, intro: '亲子 957，陪孩子长大' },
  { id: 'fm-liaoning-classic', name: '辽宁经典音乐广播', freq: 'FM95.9', city: '沈阳', kind: 'FM', category: 'arts', streamUrl: 'https://lhttp.qtfm.cn/live/20021/64k.mp3', seed: 0.7, intro: '经典曲库，整点不重样' },
  { id: 'fm-shandong-arts', name: '山东文艺广播', freq: '', city: '济南', kind: 'FM', category: 'arts', streamUrl: 'https://lhttp.qtfm.cn/live/20238/64k.mp3', seed: 0.85, intro: '时尚调频，重点服务车载人群' },

  // ---- 网络电台 / 播客 ----
  { id: 'net-liangguang', name: '两广之声音乐台', freq: '', city: '怀旧 · 网络台', kind: '网络台', category: 'net', streamUrl: 'https://lhttp.qingting.fm/live/20500149/64k.mp3', seed: 0.14, intro: '在两广，听两广，为在外的人留一盏灯' },
  { id: 'net-morning', name: '清晨音乐台', freq: '', city: '陪伴 · 网络台', kind: '网络台', category: 'net', streamUrl: 'https://lhttp.qtfm.cn/live/4915/64k.mp3', seed: 0.3, intro: '24 小时公益音乐直播' },
  { id: 'net-959', name: '959 年代音乐', freq: '', city: '年代 · 网络台', kind: '网络台', category: 'net', streamUrl: 'https://lhttp.qtfm.cn/live/5021381/64k.mp3', seed: 0.43, intro: '打开 959 听老歌，一首接一首' },
  { id: 'net-asia-cantonese', name: 'AsiaFM 亚洲粤语台', freq: '', city: '粤语 · 网络台', kind: '网络台', category: 'net', streamUrl: 'https://lhttp.qtfm.cn/live/15318569/64k.mp3', seed: 0.56, intro: '最爱广东歌，港乐交流的第一站' },
  { id: 'net-asia-music', name: 'AsiaFM 亚洲音乐台', freq: '', city: '潮流 · 网络台', kind: '网络台', category: 'net', streamUrl: 'https://lhttp.qingting.fm/live/5022405/64k.mp3', seed: 0.69, intro: '亚洲潮流音乐的第一排' },
  { id: 'net-classical', name: '50 首经典古典', freq: '', city: '古典 · 网络台', kind: '网络台', category: 'net', streamUrl: 'https://lhttp.qtfm.cn/live/5022308/64k.mp3', seed: 0.81, intro: '一支循环不断的古典歌单' },
  { id: 'net-harbin-classical', name: '冰城 1026 古典音乐', freq: '', city: '古典 · 网络台', kind: '网络台', category: 'net', streamUrl: 'https://lhttp.qtfm.cn/live/5022338/64k.mp3', seed: 0.06, intro: '古典与流行各一半' },
  { id: 'net-xijiang', name: '西江之声', freq: '', city: '怀旧 · 网络台', kind: '网络台', category: 'net', streamUrl: 'https://lhttp.qtfm.cn/live/5022379/64k.mp3', seed: 0.2, intro: '悦听音乐，回味怀旧' },
  { id: 'net-oldies', name: '怀旧好声音', freq: '', city: '怀旧 · 网络台', kind: '网络台', category: 'net', streamUrl: 'https://lhttp.qtfm.cn/live/1223/64k.mp3', seed: 0.34, intro: '写给 60、70 后的一整天' },
  { id: 'net-intl-news', name: '国际新闻', freq: '', city: '资讯 · 网络台', kind: '网络台', category: 'net', streamUrl: 'https://lhttp.qtfm.cn/live/20500172/64k.mp3', seed: 0.48, intro: '实时全球资讯，纵听世界风云' },
  { id: 'net-weather', name: '上海天气台', freq: '', city: '天气 · 网络台', kind: '网络台', category: 'net', streamUrl: 'https://lhttp.qingting.fm/live/20500176/64k.mp3', seed: 0.61, intro: '出门前五分钟的天气' },
  { id: 'net-sports', name: '体坛速听', freq: '', city: '体育 · 网络台', kind: '网络台', category: 'net', streamUrl: 'https://lhttp.qtfm.cn/live/20500171/64k.mp3', seed: 0.73, intro: '今天体坛发生了什么' },
  { id: 'net-finance', name: '海上财经', freq: '', city: '财经 · 网络台', kind: '网络台', category: 'net', streamUrl: 'https://lhttp.qingting.fm/live/20500170/64k.mp3', seed: 0.87, intro: '上海视角的财经声音' },
  { id: 'net-story-ajmide', name: '阿基米德故事会', freq: '', city: '故事 · 播客', kind: '播客', category: 'net', streamUrl: 'https://lhttp.qingting.fm/live/20500182/64k.mp3', seed: 0.94, intro: '每个故事都有反转，每个结局都值得想想' },
];

export function radioStationById(id: string): RadioStation | undefined {
  return RADIO_STATIONS.find((station) => station.id === id);
}

/** 分类色相偏移：五类电台在 token 之外只差一点点混色比例，不引入表外颜色。 */
export function radioTintBias(category: RadioCategory): number {
  switch (category) {
    case 'traffic':
      return 0.16;
    case 'news':
      return 0.32;
    case 'arts':
      return 0.48;
    case 'net':
      return 0.64;
    default:
      return 0;
  }
}

/**
 * 卡面渐变两端（0~1）：起点偏 accent，终点回落到 panelB。
 *
 * seed 的跨度拉得比较开（0.40~0.72）：42px 的小圆碟上，混色比例只差 5% 时
 * 八台看起来会是同一个绿点；拉开之后每台各有深浅，才像「不同的台」。
 */
export function radioArtMix(station: RadioStation): [number, number] {
  const bias = radioTintBias(station.category);
  return [
    Math.min(1, 0.4 + bias * 0.42 + station.seed * 0.3),
    Math.max(0, 0.04 + bias * 0.2 + station.seed * 0.1),
  ];
}

/**
 * 卡面渐变的收尾色：与 `radioArtMix()` 的终点同源，只是换成 CSS 能算的写法。
 *
 * 大播放卡的压底层（`.radio-hero__veil`）必须落在这支色上，不能落回页面底色
 * `--bg`：浅色主题里 `--bg` 是冷调灰蓝（#dfe8f2），压在暖色卡面上会在下半张卡
 * 里拐出一道灰带（粉 → 灰 → 冷白），渐变的三段就成了两截。
 * 收尾色自带 accent 的色相，压底层与台面渐变从顶到底走同一支色 —— 只加深、不换调。
 */
export function radioArtEndColor(station: RadioStation): string {
  const [, end] = radioArtMix(station);
  return `color-mix(in srgb, var(--accent) ${Math.round(end * 100)}%, var(--panel-b))`;
}

