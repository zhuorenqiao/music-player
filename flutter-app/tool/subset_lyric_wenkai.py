# lib 之外的一次性 / 可重跑脚本：给 Flutter Web 发布包裁一份「霞鹜文楷」子集。
#
# 背景（2026-12-10）：发布平台把单应用 tar.gz 限到 20MB，全量 LyricWenKai.ttf
# 25.3MB 一个人就顶爆配额（整包 26.8MB > 20MB）。安卓 / 本地预览不受限，
# 仍然用全量字体；只有线上 Web 快照换成这份子集。
#
# 子集口径与 LightSansSC（Noto Sans SC GB2312 子集）一致，另加假名：
#   · ASCII / Latin-1 / 常用标点 / 全角形式
#   · GB2312 全部 6763 汉字（歌词里的常用字全覆盖）
#   · 平假名 / 片假名（日语歌词；谚文由 LightSansKR 兜底，不占文楷额度）
# 生成的文件写到 assets/fonts/web/LyricWenKai.ttf，prepare_web_deploy.ps1
# 会在发布快照里用它替换全量字体 —— 仓库与安卓包里仍是全量原件。
#
# 用法（在 flutter-app 下）：
#   python tool\subset_lyric_wenkai.py
import os

from fontTools import subset

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
SRC = os.path.join(ROOT, "assets", "fonts", "LyricWenKai.ttf")
DST = os.path.join(ROOT, "assets", "fonts", "web", "LyricWenKai.ttf")


def keep(char: str) -> bool:
    code = ord(char)
    if code < 0x100:            # ASCII + Latin-1
        return True
    if 0x2000 <= code <= 0x206F:  # 常用标点（—— …… 引号 破折号）
        return True
    if 0x3000 <= code <= 0x303F:  # CJK 标点（「」『』、。）
        return True
    if 0x3040 <= code <= 0x30FF:  # 平假名 / 片假名
        return True
    if 0xFF00 <= code <= 0xFFEF:  # 全角形式（全角数字 / 字母 / 标点）
        return True
    try:                          # GB2312 汉字（6763 个常用字）
        char.encode("gb2312")
        return True
    except UnicodeEncodeError:
        return False


def main() -> None:
    text = "".join(chr(c) for c in range(0x110000) if keep(chr(c)))
    os.makedirs(os.path.dirname(DST), exist_ok=True)
    args = [
        SRC,
        f"--text={text}",
        "--layout-features=*",    # 文楷的气质靠连笔 / 替代字形，特性全保
        "--drop-tables+=DSIG",
        "--name-IDs=*",
        f"--output-file={DST}",
    ]
    subset.main(args)
    size_mb = os.path.getsize(DST) / 1024 / 1024
    print(f"子集已生成：{DST}（{size_mb:.2f} MB）")


if __name__ == "__main__":
    main()
