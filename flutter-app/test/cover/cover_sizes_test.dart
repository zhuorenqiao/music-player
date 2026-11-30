// test/cover/cover_sizes_test.dart
//
// 与 tests/t-cover-sizes.mjs **用例表逐条对应**（同名同值）。两侧任何一条期望值
// 不一致，就说明双端取图口径已经漂了 —— 改一边必须改两边。
import 'package:flutter_test/flutter_test.dart';
import 'package:light_music/cover/cover_sizes.dart';

void main() {
  group('档位常量', () {
    test('四个档位数值与 JS 版一致', () {
      expect(CoverSizes.thumb, 160);
      expect(CoverSizes.card, 320);
      expect(CoverSizes.full, 600);
      expect(CoverSizes.hero, 1000);
      expect(CoverSizes.fallback, 600);
      expect(CoverSizes.min, 160);
      expect(CoverSizes.max, 1000);
      expect(CoverSizes.all, <int>[160, 320, 600, 1000]);
      expect(CoverSizes.byName['thumb'], 160);
      expect(CoverSizes.byName['hero'], 1000);
    });
  });

  group('clampCoverSize', () {
    test('合法档位原样返回', () {
      expect(clampCoverSize(160), 160);
      expect(clampCoverSize(320), 320);
      expect(clampCoverSize(1000), 1000);
    });

    test('越界夹取', () {
      expect(clampCoverSize(80), 160, reason: '低于下界抬到 160');
      expect(clampCoverSize(5000), 1000, reason: '高于上界压到 1000');
    });

    test('非法输入退回默认档 600', () {
      expect(clampCoverSize(0), 600);
      expect(clampCoverSize(-1), 600);
      expect(clampCoverSize(double.nan), 600);
      expect(clampCoverSize(double.infinity), 600);
      expect(clampCoverSize('abc'), 600);
      expect(clampCoverSize(null), 600);
    });

    test('字符串数字与小数', () {
      expect(clampCoverSize('320'), 320);
      expect(clampCoverSize(333.6), 334);
    });
  });

  group('sourceOfCoverUrl', () {
    test('iTunes', () {
      expect(sourceOfCoverUrl(
        'https://is1-ssl.mzstatic.com/image/thumb/Music/v4/aa/100x100bb.jpg',
      ), CoverSourceKind.itunes);
      expect(sourceOfCoverUrl('https://itunes.apple.com/search?term=x'),
          CoverSourceKind.itunes);
    });

    test('网易云', () {
      expect(sourceOfCoverUrl(
        'https://p1.music.126.net/6y-UleORITEDbvrOLV0Q8A==/5639395138885805.jpg',
      ), CoverSourceKind.netease);
      expect(sourceOfCoverUrl('https://music.163.com/api/search/get'),
          CoverSourceKind.netease);
    });

    test('QQ 音乐', () {
      expect(sourceOfCoverUrl(
        'https://y.gtimg.cn/music/photo_new/T002R300x300M000001mrdzu00xMPx.jpg',
      ), CoverSourceKind.qq);
      expect(sourceOfCoverUrl(
        'https://y.qq.com/music/photo_new/T002R300x300M000abc.jpg',
      ), CoverSourceKind.qq);
    });

    test('不吃尺寸参数的地址归 unknown', () {
      expect(sourceOfCoverUrl('/api/cover/img?id=abc123'), CoverSourceKind.unknown);
      expect(sourceOfCoverUrl('file:///C:/covers/a.jpg'), CoverSourceKind.unknown);
      expect(sourceOfCoverUrl('data:image/svg+xml;charset=utf-8,<svg/>'),
          CoverSourceKind.unknown);
      expect(sourceOfCoverUrl(''), CoverSourceKind.unknown);
    });
  });

  group('coverSizeFor / 省流量封顶', () {
    test('正常档位', () {
      expect(coverSizeFor(CoverScene.full, saver: false), 600);
      expect(coverSizeFor(CoverScene.hero, saver: false), 1000);
      expect(coverSizeFor(CoverScene.card, saver: false), 320);
      expect(coverSizeFor(CoverScene.thumb, saver: false), 160);
    });

    test('saver 一律封顶到 card(320)，但不会抬高更小的档', () {
      expect(coverSizeFor(CoverScene.full, saver: true), 320);
      expect(coverSizeFor(CoverScene.hero, saver: true), 320);
      expect(coverSizeFor(CoverScene.card, saver: true), 320);
      expect(coverSizeFor(CoverScene.thumb, saver: true), 160);
    });

    test('CoverSizes.forScene 与函数同口径', () {
      expect(CoverSizes.forScene(CoverScene.full, saver: true), CoverSizes.card);
      expect(CoverSizes.forScene(CoverScene.hero, saver: true), CoverSizes.card);
      expect(CoverSizes.forScene(CoverScene.thumb, saver: true), CoverSizes.thumb);
      expect(CoverSizes.forScene(CoverScene.hero), CoverSizes.hero);
    });

    test('场景 enum 的档位与表对齐', () {
      expect(CoverScene.thumb.size, CoverSizes.thumb);
      expect(CoverScene.card.size, CoverSizes.card);
      expect(CoverScene.full.size, CoverSizes.full);
      expect(CoverScene.hero.size, CoverSizes.hero);
    });
  });

  group('coverUrlAt / iTunes', () {
    const itunes100 =
        'https://is1-ssl.mzstatic.com/image/thumb/Music/v4/aa/bb/100x100bb.jpg';

    test('100 → 160', () {
      expect(coverUrlAt(itunes100, CoverSizes.thumb),
          'https://is1-ssl.mzstatic.com/image/thumb/Music/v4/aa/bb/160x160bb.jpg');
    });

    test('100 → 600', () {
      expect(coverUrlAt(itunes100, CoverSizes.full),
          'https://is1-ssl.mzstatic.com/image/thumb/Music/v4/aa/bb/600x600bb.jpg');
    });

    test('保留 png 扩展名', () {
      expect(coverUrlAt('https://is1-ssl.mzstatic.com/x/100x100bb.png', CoverSizes.hero),
          'https://is1-ssl.mzstatic.com/x/1000x1000bb.png');
    });

    test('保留查询串', () {
      expect(
        coverUrlAt('https://is1-ssl.mzstatic.com/x/60x60bb.jpg?max_age=2592000',
            CoverSizes.card),
        'https://is1-ssl.mzstatic.com/x/320x320bb.jpg?max_age=2592000',
      );
    });

    test('无尺寸段原样返回', () {
      expect(
        coverUrlAt('https://is1-ssl.mzstatic.com/image/thumb/Music/v4/aa/bb/source.jpg',
            CoverSizes.card),
        'https://is1-ssl.mzstatic.com/image/thumb/Music/v4/aa/bb/source.jpg',
      );
    });

    test('显式 source 覆盖域名判定', () {
      // 上游已明确告知这是 iTunes 的图：假域名也要按 iTunes 规则改写。
      expect(
        coverUrlAt('https://x.example/a/100x100bb.png', CoverSizes.full,
            CoverSourceKind.itunes),
        'https://x.example/a/600x600bb.png',
      );
      expect(
        coverUrlAt('https://x.example/a/cover.png', CoverSizes.full,
            CoverSourceKind.itunes),
        'https://x.example/a/cover.png',
        reason: '没有尺寸段就没有可改的东西',
      );
    });
  });

  group('coverUrlAt / 网易云', () {
    test('追加 param', () {
      expect(coverUrlAt('https://p1.music.126.net/abc==/109951.jpg', CoverSizes.thumb),
          'https://p1.music.126.net/abc==/109951.jpg?param=160y160');
    });

    test('替换已有 param（宽高用 y）', () {
      expect(
        coverUrlAt('https://p1.music.126.net/abc==/109951.jpg?param=300y300',
            CoverSizes.full),
        'https://p1.music.126.net/abc==/109951.jpg?param=600y600',
      );
    });

    test('保留其它查询参数', () {
      expect(
        coverUrlAt(
          'https://p1.music.126.net/abc==/109951.jpg?imageView&thumbnail=100y100',
          CoverSizes.card,
        ),
        'https://p1.music.126.net/abc==/109951.jpg?param=320y320&imageView&thumbnail=100y100',
      );
    });

    test('保留 hash 片段', () {
      expect(
        coverUrlAt('https://p1.music.126.net/abc==/109951.jpg#frag', CoverSizes.thumb),
        'https://p1.music.126.net/abc==/109951.jpg?param=160y160#frag',
      );
    });
  });

  group('coverUrlAt / QQ 音乐', () {
    test('专辑图 T002 改尺寸', () {
      expect(
        coverUrlAt('https://y.gtimg.cn/music/photo_new/T002R300x300M000001mrdzu00xMPx.jpg',
            CoverSizes.thumb),
        'https://y.gtimg.cn/music/photo_new/T002R160x160M000001mrdzu00xMPx.jpg',
      );
    });

    test('歌手图 T001 前缀保留', () {
      expect(
        coverUrlAt('https://y.gtimg.cn/music/photo_new/T001R150x150M000abc.jpg',
            CoverSizes.full),
        'https://y.gtimg.cn/music/photo_new/T001R600x600M000abc.jpg',
      );
    });

    test('歌单图 T003 前缀保留', () {
      expect(
        coverUrlAt('https://y.gtimg.cn/music/photo_new/T003R300x300M000abc.jpg',
            CoverSizes.hero),
        'https://y.gtimg.cn/music/photo_new/T003R1000x1000M000abc.jpg',
      );
    });
  });

  group('coverUrlAt / 兜底', () {
    test('本地与 data URL 原样', () {
      expect(coverUrlAt('/api/cover/img?id=abc123', CoverSizes.thumb),
          '/api/cover/img?id=abc123');
      expect(coverUrlAt('file:///C:/covers/a.jpg', CoverSizes.hero),
          'file:///C:/covers/a.jpg');
      expect(coverUrlAt('data:image/svg+xml;charset=utf-8,<svg/>', CoverSizes.thumb),
          'data:image/svg+xml;charset=utf-8,<svg/>');
    });

    test('空串 → 空串', () {
      expect(coverUrlAt('', CoverSizes.thumb), '');
    });

    test('不传档位 → full', () {
      expect(
        coverUrlAt('https://is1-ssl.mzstatic.com/image/thumb/Music/v4/aa/bb/100x100bb.jpg'),
        'https://is1-ssl.mzstatic.com/image/thumb/Music/v4/aa/bb/600x600bb.jpg',
      );
    });
  });
}
