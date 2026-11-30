import 'package:flutter_test/flutter_test.dart';

import 'package:light_music/theme/lyric_fonts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('随包字体按需注册：加载成功后 ready，重复调用复用同一个 Future', () async {
    // 用体积小的得意黑（2.5MB）走通链路，避免整套测试跑起来时多背 24.7MB 的读盘。
    expect(isBundledLyricFont('LyricSmiley'), isTrue);
    expect(isBundledLyricFontReady('LyricSmiley'), isFalse);

    final first = ensureLyricFontLoaded(findLyricFont('smiley'));
    final second = ensureLyricFontLoaded(findLyricFont('smiley'));

    expect(await first, isTrue);
    expect(await second, isTrue);
    expect(isBundledLyricFontReady('LyricSmiley'), isTrue);

    // 已经在 engine 里注册过：再调一次直接返回 true，不再走 rootBundle。
    expect(await ensureLyricFontLoaded(findLyricFont('smiley')), isTrue);
  });

  test('系统字体不需要注册，直接返回 false', () async {
    expect(isBundledLyricFont('KaiTi'), isFalse);
    expect(await ensureLyricFontLoaded(findLyricFont('kai')), isFalse);
    expect(await ensureLyricFontLoaded(kDefaultLyricFont), isFalse);
  });
}
