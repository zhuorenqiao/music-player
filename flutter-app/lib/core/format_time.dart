// lib/core/format_time.dart
//
// 与 React 端 `formatTime`（`src/App.tsx:179-187`）**同一条口径**：
//   `${minutes}:${ss}` —— 分钟不补零（`0:00` / `3:45` / `65:30`），秒补两位；
//   未知（null / NaN / ±Infinity）与负数一律 `--:--`。
// 面板统计行、曲目时长、最近记录、进度条两端都用这一个函数（React 侧同理），
// 所以只要口径一致，双端所有时间文字的宽度与内容就一致。
const String kTimeUnknown = '--:--';

String _two(int v) => v.toString().padLeft(2, '0');

/// 播放进度：`m:ss`，未知 / 负数返回 [kTimeUnknown]。
String formatTime(double? seconds) {
  if (seconds == null || !seconds.isFinite || seconds < 0) return kTimeUnknown;
  final total = seconds.floor();
  return '${total ~/ 60}:${_two(total % 60)}';
}

/// 列表总时长：与 [formatTime] 完全同口径。
///
/// React 的统计行直接调 `formatTime(totalDuration)`，没有「超过一小时才带
/// 小时位」的写法；两条口径并存会让双端在同一份数据上显示不同的字。
String formatTotal(double? seconds) => formatTime(seconds);
