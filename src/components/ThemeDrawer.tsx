/**
 * ThemeDrawer.tsx —— 换肤抽屉
 *
 * 菜单里点「换肤」后弹出的二级抽屉。外观分成三个独立维度：
 * · 皮肤：经典（原版霓虹）/ 中国风（宣纸墨色 + 朱砂）/ 插画（手绘场景：蓝天白云 + 月亮星星）
 * · 明暗模式：系统 / 浅色 / 深色
 * · 主题色：薄荷 / 粉色 / 蓝色（非经典皮肤自带配色，这一组只在经典皮肤下生效）
 * 选中即时生效，抽屉不关，可以来回比对。
 */

import { Drawer } from './Drawer';
import { COLOR_OPTIONS, MODE_OPTIONS, SKIN_OPTIONS, useTheme } from '../state/theme';

export function ThemeDrawer({ open, onClose }: { open: boolean; onClose: () => void }) {
  const { skin, mode, color, resolvedMode, setSkin, setMode, setColor } = useTheme();

  return (
    <Drawer open={open} onClose={onClose} title="换肤" hint="皮肤、明暗和主题色分开设置，选择会记住">
      <section className="theme-group" aria-label="皮肤">
        <p className="theme-group__title">皮肤</p>
        <div className="skin-options" role="group" aria-label="皮肤">
          {SKIN_OPTIONS.map((option) => (
            <button
              key={option.id}
              className={`skin-option skin-option--${option.id}`}
              type="button"
              aria-pressed={skin === option.id}
              title={option.hint}
              onClick={() => setSkin(option.id)}
              style={{
                ['--sw-a' as string]: option.swatch[0],
                ['--sw-b' as string]: option.swatch[1],
              }}
            >
              <span className="skin-option__plate" aria-hidden="true" />
              <span className="skin-option__text">
                <span className="skin-option__name">{option.name}</span>
                <span className="skin-option__hint">{option.hint}</span>
              </span>
            </button>
          ))}
        </div>
      </section>

      <section className="theme-group" aria-label="明暗模式">
        <p className="theme-group__title">明暗模式</p>
        <div className="theme-seg" role="group" aria-label="明暗模式">
          {MODE_OPTIONS.map((option) => (
            <button
              key={option.id}
              className="theme-seg__item"
              type="button"
              aria-pressed={mode === option.id}
              title={option.hint}
              onClick={() => setMode(option.id)}
            >
              {option.name}
            </button>
          ))}
        </div>
        {mode === 'system' && (
          <p className="theme-group__hint" role="status">当前跟随系统：{resolvedMode === 'dark' ? '深色' : '浅色'}</p>
        )}
      </section>

      {skin === 'classic' ? (
        <section className="theme-group" aria-label="主题色">
          <p className="theme-group__title">主题色</p>
          <div className="theme-swatches" role="group" aria-label="主题色">
            {COLOR_OPTIONS.map((option) => (
              <button
                key={option.id}
                className={`theme-swatch theme-swatch--${option.id}`}
                type="button"
                aria-pressed={color === option.id}
                title={option.hint}
                onClick={() => setColor(option.id)}
              >
                <span className="theme-swatch__dot" aria-hidden="true" />
                <span>{option.name}</span>
              </button>
            ))}
          </div>
        </section>
      ) : (
        <p className="theme-group__hint">这套皮肤自带配色，主题色只在「经典」皮肤下生效。</p>
      )}
    </Drawer>
  );
}