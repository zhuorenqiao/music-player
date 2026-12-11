"""生成无缝（横向可平铺）的水墨雾纹理。

为什么需要它：
  现在雾是一个「均匀的径向渐变圆」，整体缓慢横移时除了边缘，每个像素几乎不变，
  人眼没有参照物，看着就是没动。真实的雾在飘，靠的是**内部疏密在流动**。
  所以把雾做成一层实色 + 一张絮状 alpha 遮罩，横移遮罩 —— 看到的是雾里的絮在流。

算法：
  频域随机相位合成（IFFT 天然周期，横向无缝），幅度 1/f^β，β 越大越柔和；
  纵向频率乘一个系数，让絮状沿横向拉长（像被风拖过）。这是标准 fBm 云噪声的做法。

用法：python tools/sangmo-scene/make-mist-texture.py
产物：src/assets/sangmo/mist-veil.webp  （大团软絮，1024×512，白色 + alpha）
      src/assets/sangmo/mist-wisp.webp  （细丝，叠在 veil 上，两层不同速度更"活"）
"""
import os

import numpy as np
from PIL import Image

OUT_DIR = os.path.join(os.path.dirname(__file__), '..', '..', 'src', 'assets', 'sangmo')
W = 1024
# 高度按雾缕的真实比例定：雾缕在屏幕上是 461×138（约 3.34:1），CSS 里 mask-size 是
# 「50% 100%」—— 横向会被压 2.2 倍、纵向几乎不压。原来 H=512（2:1）纵向被压 3 倍多，
# 絮团全成了平缓的横条，渲染出来就是一层匀白的纱（2026-12-07 的教训）。
H = 307


def fbm(seed, beta, stretch, lo_pct, hi_pct, gamma, band=None, floor=0.0, ceil=1.0):
    """一张可横向平铺的 fBm 噪声，返回 0..1 的 float 数组。

    band=(中心, 对数带宽)：只留「在这个尺度上」的絮。
    纯 1/f^β 的低频占绝对多数 —— 渲染出来是一大片极缓的明暗，横移时人眼看不出
    形状在流（2026-12-07 就是这个毛病：纹理上只有两三个大团，屏幕上就是一层纱）。
    带通之后每个絮团在屏幕上是 80~140px，才认得出「雾里的絮」。
    """
    rng = np.random.default_rng(seed)
    # 注：横向拉长 = 压制**横向**的高频，所以乘在 fx 上。乘在 fy 上会反过来得到一道道
    # 竖直亮带（第一版就是这个错误，看着像一条光柱）。
    fx0 = np.fft.fftfreq(W)[None, :]
    fy0 = np.fft.fftfreq(H)[:, None]
    fx = fx0 * stretch
    fy = fy0
    f = np.sqrt(fx ** 2 + fy ** 2)
    f[0, 0] = 1e-6
    amp = 1.0 / (f ** beta)
    if band is not None:
        # 带通频率用**未拉伸**的原始频率（cycles/px）：周期数 = freq × 边长。
        # 拿拉伸后的 fx 去算，横向成分会被整体推出带外，只剩极细的条纹（踩过）。
        center, sigma = band
        f_phys = np.sqrt(fx0 ** 2 + fy0 ** 2)
        f_phys[0, 0] = center
        amp = amp * np.exp(-((np.log(f_phys) - np.log(center)) ** 2) / (2 * sigma ** 2))
    phase = rng.uniform(0, 2 * np.pi, (H, W))
    field = np.real(np.fft.ifft2(amp * np.exp(1j * phase)))
    field = (field - field.min()) / (field.max() - field.min())
    lo, hi = np.percentile(field, [lo_pct, hi_pct])
    field = np.clip((field - lo) / max(hi - lo, 1e-6), 0, 1) ** gamma
    # 压缩动态范围：雾不能有「0 到满」的落差 —— 那样渲染出来是几块浓灰斑配一片空，
    # 读成墨污；水汽是整片都有一层、只有薄厚之差，所以抬底、压顶。
    return floor + (ceil - floor) * field


def save(arr, name):
    alpha = (np.clip(arr, 0, 1) * 255).astype(np.uint8)
    white = np.full((H, W, 3), 255, np.uint8)
    img = Image.fromarray(np.dstack([white, alpha]), 'RGBA')
    path = os.path.join(OUT_DIR, name)
    img.save(path, 'WEBP', quality=88, method=6)
    print(f'{name}: {os.path.getsize(path) / 1024:.0f} KB  '
          f'alpha p50/p90/max = {np.percentile(arr, 50):.2f}/{np.percentile(arr, 90):.2f}/{arr.max():.2f}')


def main():
    # 尺度：带通中心 5 周期 / 纹理宽 —— 一张纹理横着正好摆五个絮团，
    #   每个在屏幕上约 100px（雾缕 620 画稿宽、mask 横向走半个元素），一眼能认出是
    #   「雾里的絮」。γ 压到 1.05：浓淡拉开，才像墨在水里化开，不是一层灰。
    # 密度：只压掉最暗的 2%，让每寸雾都有明暗 —— 整片在流才看得出来。
    save(fbm(seed=11, beta=1.6, stretch=1.35, lo_pct=12, hi_pct=99, gamma=0.82,
             band=(0.0049, 0.32), floor=0.52, ceil=0.78), 'mist-veil.webp')
    # 细丝：更细、更碎，叠在大团上当"翻滚"。压得很轻 —— 它只是让雾面动起来的纹理，
    # 不是第二层墨
    save(fbm(seed=29, beta=1.4, stretch=1.2, lo_pct=16, hi_pct=99, gamma=0.95,
             band=(0.0105, 0.34), floor=0.1, ceil=0.42), 'mist-wisp.webp')


if __name__ == '__main__':
    main()
