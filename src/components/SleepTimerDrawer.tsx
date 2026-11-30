/**
 * SleepTimerDrawer.tsx —— 睡眠定时器（表单 + 「更多」里的二级抽屉）
 *
 * 2026-11-29 起全站只有**一个入口**：[SleepTimerDrawer] —— 从「更多」菜单进来，
 * 一级菜单里先出现「睡眠定时器」一行（跑着时行尾显示剩余 mm:ss），点它再弹这张
 * 抽屉。原先控制条 / 音乐页页头 / 电台页页头 / 休眠页页头四处的闹钟小按钮
 * （带一块 244px 浮层）已全部撤掉，浮层壳与其落位计算一并删除 —— 见 git 历史
 * 该文件旧名 `SleepTimerButton.tsx`。
 *
 * 表单（[SleepTimerForm]）：**拖动滑杆**选时长（1 分钟 ~ 4 小时），下面另留一根
 * **自定义**输入框；跑起来后顶部多一行「剩余 mm:ss + 取消定时」。
 *
 * 抽屉挂在 `Drawer` 里（与「换肤」同一条二级抽屉通道），不再自绘 portal。
 */

import { useState } from 'react';
import { Drawer } from './Drawer';
import {
  SLEEP_TIMER_DEFAULT_MINUTES, SLEEP_TIMER_MAX_MINUTES, SLEEP_TIMER_MIN_MINUTES,
  useSleepTimer,
} from '../state/sleep-timer';

/** 闹钟图标：viewBox 24、圆 r7.2（cy 13）+ 两段指针 + 两条「铃柄」，描边 1.8 圆端。
 *  按钮、菜单行、抽屉三处共用同一枚，改一处三处一起变。 */
export function SleepTimerIcon({ className = 'icon' }: { className?: string }) {
  return (
    <svg
      viewBox="0 0 24 24"
      className={className}
      fill="none"
      stroke="currentColor"
      strokeWidth="1.8"
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
    >
      <circle cx="12" cy="13" r="7.2" />
      <path d="M12 9.6V13l2.4 1.6" />
      <path d="M4.6 5.4 7 7.8" />
      <path d="M19.4 5.4 17 7.8" />
    </svg>
  );
}

/**
 * 定时器表单：只有「更多」二级抽屉这一处壳。
 *
 * 只管道具与读数，不带壳（抽屉壳在 `Drawer` 里）—— 样式靠 `.sleep-timer__*` 一族。
 */
function SleepTimerForm({ onDone }: { onDone: () => void }) {
  const { deadline, remainingText, start, cancel } = useSleepTimer();
  /** 即将设定的分钟数（滑杆与自定义输入共用这一个值） */
  const [minutes, setMinutes] = useState(SLEEP_TIMER_DEFAULT_MINUTES);
  /** 自定义输入框里的原始文本（可能为空或越界，所以和 minutes 分开存） */
  const [custom, setCustom] = useState(String(SLEEP_TIMER_DEFAULT_MINUTES));

  const running = deadline !== null;

  /** 滑杆位置 → 分钟数。滑杆走的是对数量级，短时长（1~30 分）占的行程更宽。 */
  const toMinutes = (position: number): number => {
    const t = position / 100;
    const min = SLEEP_TIMER_MIN_MINUTES;
    const max = SLEEP_TIMER_MAX_MINUTES;
    // 指数映射：低端分辨率高（1、2、3…分明），高端自然变粗（240…）
    const value = min * Math.pow(max / min, t);
    return Math.round(value);
  };

  /** 分钟数 → 滑杆位置（toMinutes 的反函数，给滑杆的 value 用） */
  const toPosition = (value: number): number => {
    const min = SLEEP_TIMER_MIN_MINUTES;
    const max = SLEEP_TIMER_MAX_MINUTES;
    const clamped = Math.min(max, Math.max(min, value));
    return (Math.log(clamped / min) / Math.log(max / min)) * 100;
  };

  /** 拖动滑杆：同步更新分钟数与自定义输入框的文本 */
  const onSlide = (position: number) => {
    const next = toMinutes(position);
    setMinutes(next);
    setCustom(String(next));
  };

  /** 自定义输入：只在合法时改「即将设定的分钟数」，非法输入不影响已选的档。 */
  const onCustomChange = (text: string) => {
    setCustom(text);
    const value = Number(text);
    if (text.trim() !== '' && Number.isFinite(value)
      && value >= SLEEP_TIMER_MIN_MINUTES && value <= SLEEP_TIMER_MAX_MINUTES) {
      setMinutes(Math.round(value));
    }
  };

  /** 滑杆下方那句说明：不足 1 小时报「X 分钟」，否则报「X 小时 Y 分钟」 */
  const readout = minutes >= 60
    ? `${Math.floor(minutes / 60)} 小时${minutes % 60 ? ` ${minutes % 60} 分钟` : ''}`
    : `${minutes} 分钟`;

  /** 滑杆右端上限的同样格式（240 分钟 = 4 小时） */
  const maxReadout = SLEEP_TIMER_MAX_MINUTES >= 60
    ? `${Math.floor(SLEEP_TIMER_MAX_MINUTES / 60)} 小时${SLEEP_TIMER_MAX_MINUTES % 60 ? ` ${SLEEP_TIMER_MAX_MINUTES % 60} 分钟` : ''}`
    : `${SLEEP_TIMER_MAX_MINUTES} 分钟`;

  return (
    <>
      {running && (
        <div className="sleep-timer__running">
          <span className="sleep-timer__running-text">剩余 {remainingText}</span>
          <button
            type="button"
            className="sleep-timer__cancel"
            onClick={() => {
              cancel();
              onDone();
            }}
          >
            取消定时
          </button>
        </div>
      )}

      {/* 拖动滑杆选时长（1 分钟 ~ 4 小时），精确数值走下面的自定义输入 */}
      <div className="sleep-timer__slide">
        <div className="sleep-timer__slide-head">
          <span className="sleep-timer__slide-value">{readout}</span>
          <span className="sleep-timer__slide-range">
            {SLEEP_TIMER_MIN_MINUTES} 分钟 – {maxReadout}
          </span>
        </div>
        <div className="sleep-timer__range-wrap">
          <input
            className="sleep-timer__range"
            type="range"
            min={0}
            max={100}
            step={0.1}
            value={toPosition(minutes)}
            aria-label={`睡眠定时时长，当前 ${readout}`}
            aria-valuetext={readout}
            style={{ ['--sleep-percent' as string]: `${toPosition(minutes)}%` }}
            onChange={(event) => onSlide(Number(event.target.value))}
          />
        </div>
      </div>

      <label className="sleep-timer__custom">
        <span className="sleep-timer__custom-label">自定义</span>
        <input
          className="sleep-timer__input"
          type="number"
          inputMode="numeric"
          min={SLEEP_TIMER_MIN_MINUTES}
          max={SLEEP_TIMER_MAX_MINUTES}
          step={1}
          value={custom}
          aria-label="自定义分钟数"
          onChange={(event) => onCustomChange(event.target.value)}
        />
        <span className="sleep-timer__custom-label">分钟</span>
      </label>

      <button
        type="button"
        className="sleep-timer__start"
        onClick={() => {
          start(minutes);
          onDone();
        }}
      >
        {running ? '重新计时' : '开始'}
      </button>
    </>
  );
}

/**
 * 「更多」菜单里的二级抽屉（`.drawer__panel--narrow`，与一级菜单同宽）。
 *
 * 一级抽屉先收完再弹这一层（时序在 `LibraryMenu.tsx`，与「换肤」同序）——两层叠着
 * 会让 Esc / 遮罩语义变糊。表单装在一张 `--tint-1` 的卡里，卡片规格与 `.menu-row`
 * 一族同源（14 圆角 / 1px 描边 / 14px 内边距）。
 */
export function SleepTimerDrawer({ open, onClose }: { open: boolean; onClose: () => void }) {
  return (
    <Drawer
      open={open}
      onClose={onClose}
      title="睡眠定时器"
      hint="到点自动暂停音乐、电台与睡眠声景"
      width="narrow"
    >
      <div className="sleep-timer__card">
        <SleepTimerForm onDone={onClose} />
      </div>
    </Drawer>
  );
}