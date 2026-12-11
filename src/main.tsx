import { StrictMode } from 'react';
import { createRoot } from 'react-dom/client';
import App from './App';
import './styles/app.css';
// 皮肤覆写层放在 app.css 之后：同权重下后加载者生效，皮肤规则也只以 data-skin 收口
import './styles/skin-sangmo.css';
import './styles/skin-kids.css';

/**
 * 把「可见视口高度」写进 CSS 变量。
 *
 * 移动端浏览器 / WebView 的 `100vh` 取的是大视口（地址栏收起后的高度），
 * 地址栏还在时它会比真正能看见的区域高出一截，整页因此多出几十像素的滚动，
 * 底部走带被顶到屏幕外。`svh` 只能救新内核，这里直接从 `innerHeight` 取实测值，
 * 老 WebView 也能一屏放下。键盘弹出或旋转时同步刷新。
 */
const syncAppHeight = () => {
  document.documentElement.style.setProperty('--app-height', `${window.innerHeight}px`);
};

syncAppHeight();
window.addEventListener('resize', syncAppHeight);
window.addEventListener('orientationchange', syncAppHeight);
window.visualViewport?.addEventListener('resize', syncAppHeight);

const container = document.getElementById('root');
if (!container) {
  throw new Error('找不到 #root 挂载点');
}

createRoot(container).render(
  <StrictMode>
    <App />
  </StrictMode>,
);
