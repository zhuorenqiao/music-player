// test/core/format_time_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:light_music/core/format_time.dart';

void main() {
  test('未知 / 负数一律 --:--（React 同口径）', () {
    expect(formatTime(null), '--:--');
    expect(formatTime(double.nan), '--:--');
    expect(formatTime(double.infinity), '--:--');
    expect(formatTotal(double.nan), '--:--');
    expect(formatTime(-3), '--:--');
  });

  test('m:ss：分钟不补零、秒补两位、向下取整', () {
    expect(formatTime(0), '0:00');
    expect(formatTime(9.9), '0:09');
    expect(formatTime(65), '1:05');
    expect(formatTime(600.7), '10:00');
  });

  test('总时长与 formatTime 同一条口径（超过一小时走分钟累加）', () {
    expect(formatTotal(3599), '59:59');
    expect(formatTotal(3600), '60:00');
    expect(formatTotal(3725), '62:05');
  });
}
