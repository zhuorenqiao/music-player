// lib/ui/kids_page_top_glass.dart
//
// 插画皮肤的「页顶玻璃」（对译 `skin-kids.css` 4.3 节）：
// 电台 / 休眠页的问候语用 accent 小字，压在天空画上会看不清；在页面内容
// 下面铺一层上白下透的渐变，只压头部，40% 以下完全透出整页画。
// 夜间换成同族深蓝。
//
// 位置：`body::after` 是 z-index:-1，在页面内容之下、body::before 的画之上。
// Flutter 里放在页面 body 的 Stack 第一层，PageWash 之上即可。
import 'package:flutter/material.dart';

class KidsPageTopGlass extends StatelessWidget {
  const KidsPageTopGlass({required this.dark, super.key});

  final bool dark;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: DecoratedBox(
        key: const Key('kids-page-top-glass'),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: dark
                ? const [
                    Color(0xB8070F20), // rgba(7,15,32,.72)
                    Color(0x80070F20), // .50
                    Color(0x24070F20), // .14
                    Color(0x00070F20),
                  ]
                : const [
                    Color(0xDBFFFFFF), // rgba(255,255,255,.86)
                    Color(0xA8FFFFFF), // .66
                    Color(0x38FFFFFF), // .22
                    Color(0x00FFFFFF),
                  ],
            stops: const [0, 0.18, 0.40, 0.62],
          ),
        ),
      ),
    );
  }
}
