"""make_app_icons.py —— 从左上角 logo 的 1024px 母版切出各平台图标。

母版由 Flutter 自己渲染（`tool/brand/render_brand_master_test.dart` +
`--update-goldens`），所以与界面里 `ui/header.dart` 的 `_Brand` **逐像素同源**：
深色底 + 13/40 圆角 + 1px accentLine 描边 + accentSoft→cardB 渐变 + 18/40 的
`graphic_eq` 图标。

产出：
  android/app/src/main/res/mipmap-*/ic_launcher.png              旧版（API<26）整块 logo
  android/app/src/main/res/mipmap-*/ic_launcher_foreground.png   自适应前景（只有图标条）
  android/app/src/main/res/mipmap-*/ic_launcher_monochrome.png   主题化图标（单色）
  android/app/src/main/res/drawable/ic_launcher_background.xml   自适应背景渐变
  android/app/src/main/res/mipmap-anydpi-v26/ic_launcher.xml     自适应图标声明
  windows/runner/resources/app_icon.ico                          桌面快捷方式 / 任务栏图标
  web/favicon.png                                                浏览器页签 / 书签
  web/icons/favicon-32.png                                       页签兜底（16/32 小尺寸）
  web/icons/Icon-192.png, Icon-512.png                           PWA / 安装到桌面
  web/icons/Icon-maskable-192.png, Icon-maskable-512.png         可蒙版图标（满幅底 + 安全区）
  web/icons/apple-touch-icon-180.png                             iOS 添加到主屏

用法（在 flutter-app 目录）：
  python tool/make_app_icons.py          全部平台
  python tool/make_app_icons.py --web    只重刷 web 那几张
"""
from __future__ import annotations

import os
import sys

from PIL import Image, ImageChops, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RES = os.path.join(ROOT, "android", "app", "src", "main", "res")
MASTER_TILE = os.path.join(ROOT, "tool", "brand", "app_icon_master.png")
MASTER_GLYPH = os.path.join(ROOT, "tool", "brand", "app_icon_glyph.png")
ICO_PATH = os.path.join(ROOT, "windows", "runner", "resources", "app_icon.ico")
WEB = os.path.join(ROOT, "web")
WEB_ICONS = os.path.join(WEB, "icons")

# 页签图标 = React 版 public/favicon.svg 的同一套图形与配色：
# 圆角方块（13/40 圆角）+ 五条圆头音柱 + 薄荷描边，两端页签看起来是同一个 logo。
FAVICON_BG = (10, 14, 20)
FAVICON_ACCENT = (46, 230, 168)
FAVICON_RECT = (6.0, 6.0, 506.0, 506.0)
FAVICON_RADIUS = 140.0
FAVICON_STROKE = 8.0
FAVICON_BARS = (
    (65.06, 213.33, 40.53, 85.33),
    (150.4, 128.0, 40.53, 256.0),
    (235.73, 64.0, 40.53, 384.0),
    (321.07, 149.33, 40.53, 213.33),
    (406.4, 213.33, 40.53, 85.33),
)

# 可蒙版图标（maskable）里图标条的高度占比：0.44 × 画布，稳稳落在 80% 安全区内。
MASKABLE_GLYPH_RATIO = 0.44

# logo 的圆角是 13/40，等比放大即是 32.5%。
CORNER_RATIO = 13.0 / 40.0

# 旧版图标（API < 26）：48dp 起每档 +1/2。
LEGACY = {
    "mipmap-mdpi": 48,
    "mipmap-hdpi": 72,
    "mipmap-xhdpi": 96,
    "mipmap-xxhdpi": 144,
    "mipmap-xxxhdpi": 192,
}

# 自适应图标：前景是 108dp 画布，内容须落在中间 66dp 安全区内。
ADAPTIVE = {
    "mipmap-mdpi": 108,
    "mipmap-hdpi": 162,
    "mipmap-xhdpi": 216,
    "mipmap-xxhdpi": 324,
    "mipmap-xxxhdpi": 432,
}

# 图标条在自适应画布里的高度占比：0.48 × 108 ≈ 52dp，落在 66dp 安全区内。
GLYPH_RATIO = 0.48


def rounded_tile(master: Image.Image, size: int) -> Image.Image:
    """整块 logo：等比缩放 + 圆角蒙版（4× 超采样消除锯齿）。"""
    scale = 4
    mask = Image.new("L", (size * scale, size * scale), 0)
    draw = ImageDraw.Draw(mask)
    radius = int(round(CORNER_RATIO * size * scale))
    draw.rounded_rectangle(
        [0, 0, size * scale - 1, size * scale - 1], radius=radius, fill=255
    )
    mask = mask.resize((size, size), Image.LANCZOS)
    out = master.resize((size, size), Image.LANCZOS).convert("RGBA")
    out.putalpha(mask)
    return out


def glyph_layer(
    glyph: Image.Image,
    size: int,
    color: tuple[int, int, int] | None,
    ratio: float = GLYPH_RATIO,
) -> Image.Image:
    """自适应前景：只留图标条，居中、透明底。color=None 时保留薄荷原色。"""
    bbox = glyph.getbbox()
    if bbox is None:
        raise SystemExit("glyph master 是空的")
    bars = glyph.crop(bbox)
    if color is not None:
        alpha = bars.getchannel("A")
        solid = Image.new("RGBA", bars.size, color + (255,))
        solid.putalpha(alpha)
        bars = solid
    target = size * ratio
    ratio = target / bars.height
    scaled = bars.resize(
        (max(1, round(bars.width * ratio)), max(1, round(bars.height * ratio)),
        ), Image.LANCZOS
    )
    canvas = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    canvas.paste(scaled, ((size - scaled.width) // 2, (size - scaled.height) // 2), scaled)
    return canvas


def diagonal_gradient(size: int, start: tuple[int, int, int], end: tuple[int, int, int]) -> Image.Image:
    """左上 → 右下的线性渐变，不透明 RGBA。"""
    img = Image.new("RGBA", (size, size))
    px = img.load()
    span = 2 * (size - 1) if size > 1 else 1
    for y in range(size):
        for x in range(size):
            t = (x + y) / span
            px[x, y] = (
                round(start[0] + (end[0] - start[0]) * t),
                round(start[1] + (end[1] - start[1]) * t),
                round(start[2] + (end[2] - start[2]) * t),
                255,
            )
    return img


def favicon_mark(size: int) -> Image.Image:
    """浏览器页签图标：按 React 版 favicon.svg 的 512 栅格等比缩放，

    圆角外透明（浏览器深色页签里看到的就是那块圆角方块），与 React 端一致。
    """
    ss = 8 if size <= 64 else 4          # 小图标超采样多一点，圆头音柱才不糊
    n = size * ss
    k = n / 512.0

    canvas = Image.new("RGBA", (n, n), (0, 0, 0, 0))
    box = [v * k for v in FAVICON_RECT]
    radius = FAVICON_RADIUS * k

    mask = Image.new("L", (n, n), 0)
    ImageDraw.Draw(mask).rounded_rectangle(box, radius=radius, fill=255)

    # 深底
    canvas.paste(Image.new("RGBA", (n, n), FAVICON_BG + (255,)), (0, 0), mask)

    # 薄荷渐变罩（26% → 6%，对角）
    glow = Image.new("RGBA", (n, n))
    gpx = glow.load()
    span = 2 * (n - 1)
    for y in range(n):
        for x in range(n):
            t = (x + y) / span
            gpx[x, y] = FAVICON_ACCENT + (round((0.26 * (1 - t) + 0.06 * t) * 255),)
    glow.putalpha(ImageChops.multiply(glow.getchannel("A"), mask))
    canvas = Image.alpha_composite(canvas, glow)

    draw = ImageDraw.Draw(canvas)
    draw.rounded_rectangle(
        box, radius=radius, outline=FAVICON_ACCENT + (140,), width=max(1, round(FAVICON_STROKE * k))
    )
    for bx, by, bw, bh in FAVICON_BARS:
        draw.rounded_rectangle(
            [bx * k, by * k, (bx + bw) * k, (by + bh) * k],
            radius=(bw / 2) * k,
            fill=FAVICON_ACCENT + (255,),
        )

    return canvas.resize((size, size), Image.LANCZOS)


def maskable_icon(
    size: int, start: tuple[int, int, int], end: tuple[int, int, int], glyph: Image.Image
) -> Image.Image:
    """可蒙版图标：满幅渐变底（系统自己裁形状），图标条落在 80% 安全区里。"""
    canvas = diagonal_gradient(size, start, end)
    canvas.alpha_composite(glyph_layer(glyph, size, None, ratio=MASKABLE_GLYPH_RATIO))
    return canvas


def opaque_tile(master: Image.Image, size: int, bg: tuple[int, int, int] = (8, 11, 16)) -> Image.Image:
    """iOS 主屏图标不收透明：圆角外补成母版那颗深色，避免系统填成黑边。"""
    canvas = Image.new("RGBA", (size, size), bg + (255,))
    canvas.alpha_composite(rounded_tile(master, size))
    return canvas


def write_web_icons(
    tile_master: Image.Image,
    glyph_master: Image.Image,
    start: tuple[int, int, int],
    end: tuple[int, int, int],
) -> None:
    """web/ 下的页签与安装图标，全部由母版重新切，不手改 png。"""
    os.makedirs(WEB_ICONS, exist_ok=True)

    favicon_mark(64).save(os.path.join(WEB, "favicon.png"))
    favicon_mark(32).save(os.path.join(WEB_ICONS, "favicon-32.png"))
    print("web  favicon.png (64px) + icons/favicon-32.png")

    for size in (192, 512):
        rounded_tile(tile_master, size).save(os.path.join(WEB_ICONS, f"Icon-{size}.png"))
    print("web  icons/Icon-192.png + Icon-512.png")

    for size in (192, 512):
        maskable_icon(size, start, end, glyph_master).save(
            os.path.join(WEB_ICONS, f"Icon-maskable-{size}.png")
        )
    print("web  icons/Icon-maskable-192.png + Icon-maskable-512.png")

    opaque_tile(tile_master, 180).save(os.path.join(WEB_ICONS, "apple-touch-icon-180.png"))
    print("web  icons/apple-touch-icon-180.png")


def hex_color(pixel: tuple[int, int, int, int]) -> str:
    return "#{:02X}{:02X}{:02X}".format(*pixel[:3])


def main() -> int:
    if not (os.path.exists(MASTER_TILE) and os.path.exists(MASTER_GLYPH)):
        print("缺少母版：先跑 flutter test --update-goldens tool/brand/render_brand_master_test.dart",
              file=sys.stderr)
        return 1

    only_web = "--web" in sys.argv[1:]

    tile_master = Image.open(MASTER_TILE).convert("RGBA")
    glyph_master = Image.open(MASTER_GLYPH).convert("RGBA")

    # 渐变两端从母版取样：取圆角块内部的左上 / 右下两点（避开描边与图标条）。
    tl_px = tuple(tile_master.getpixel((160, 160))[:3])
    br_px = tuple(tile_master.getpixel((864, 864))[:3])
    tl = hex_color(tl_px)
    br = hex_color(br_px)
    print(f"渐变端点：{tl} → {br}")

    if only_web:
        write_web_icons(tile_master, glyph_master, tl_px, br_px)
        return 0

    for folder, size in LEGACY.items():
        out_dir = os.path.join(RES, folder)
        os.makedirs(out_dir, exist_ok=True)
        rounded_tile(tile_master, size).save(os.path.join(out_dir, "ic_launcher.png"))
        print(f"legacy  {folder}/ic_launcher.png ({size}px)")

    for folder, size in ADAPTIVE.items():
        out_dir = os.path.join(RES, folder)
        os.makedirs(out_dir, exist_ok=True)
        glyph_layer(glyph_master, size, None).save(
            os.path.join(out_dir, "ic_launcher_foreground.png")
        )
        glyph_layer(glyph_master, size, (255, 255, 255)).save(
            os.path.join(out_dir, "ic_launcher_monochrome.png")
        )
        print(f"adaptive {folder}/ic_launcher_foreground.png ({size}px)")

    drawable_dir = os.path.join(RES, "drawable")
    os.makedirs(drawable_dir, exist_ok=True)
    background_xml = (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        "<!-- 自适应图标底色：取 ui/header.dart 那颗 logo 圆角块的渐变两端\n"
        "     （深色薄荷底 + accentSoft→cardB），由 tool/make_app_icons.py 生成。 -->\n"
        '<shape xmlns:android="http://schemas.android.com/apk/res/android"\n'
        '    android:shape="rectangle">\n'
        f'    <gradient android:type="linear" android:angle="315"\n'
        f"        android:startColor=\"{tl}\" android:endColor=\"{br}\" />\n"
        "</shape>\n"
    )
    with open(os.path.join(drawable_dir, "ic_launcher_background.xml"), "w",
              encoding="utf-8", newline="\n") as f:
        f.write(background_xml)

    anydpi_dir = os.path.join(RES, "mipmap-anydpi-v26")
    os.makedirs(anydpi_dir, exist_ok=True)
    adaptive_xml = (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        "<adaptive-icon xmlns:android=\"http://schemas.android.com/apk/res/android\">\n"
        '    <background android:drawable="@drawable/ic_launcher_background" />\n'
        '    <foreground android:drawable="@mipmap/ic_launcher_foreground" />\n'
        '    <monochrome android:drawable="@mipmap/ic_launcher_monochrome" />\n'
        "</adaptive-icon>\n"
    )
    with open(os.path.join(anydpi_dir, "ic_launcher.xml"), "w",
              encoding="utf-8", newline="\n") as f:
        f.write(adaptive_xml)

    ico_dir = os.path.dirname(ICO_PATH)
    os.makedirs(ico_dir, exist_ok=True)
    rounded_tile(tile_master, 256).save(
        ICO_PATH,
        sizes=[(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)],
    )
    print(f"windows app_icon.ico")

    write_web_icons(tile_master, glyph_master, tl_px, br_px)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
