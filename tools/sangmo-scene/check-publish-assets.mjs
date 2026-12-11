// tools/sangmo-scene/check-publish-assets.mjs
// 检查发布包里的资源引用方式：
//   · CSS 里的 url() 必须是**相对地址**（走应用域名 → 302 换签名地址）
//   · JS 里不能出现 tree-*.webp 的绝对引用（平台会改写成不带签名的 CDN 地址 → 403 + ORB）
import { readFileSync, readdirSync } from 'node:fs';
import path from 'node:path';

const publish = path.resolve(process.cwd(), 'publish');
const assetsDir = path.join(publish, 'assets');
const files = readdirSync(assetsDir);

const css = files.filter(f => f.endsWith('.css')).map(f => readFileSync(path.join(assetsDir, f), 'utf8')).join('\n');
const js = files.filter(f => f.endsWith('.js')).map(f => readFileSync(path.join(assetsDir, f), 'utf8')).join('\n');

const urls = [...new Set(css.match(/url\([^)]*(?:tree-|mountain-)[^)]*\)/g) || [])];
console.log('--- CSS 里的 url() ---');
urls.forEach(u => console.log('  ' + u));

const badCss = urls.filter(u => /^url\(["']?https?:/i.test(u));
console.log(badCss.length ? '❌ CSS 里有绝对地址：' + badCss.join(', ') : '✅ CSS 全是相对地址');

const jsHits = [...new Set(js.match(/[^\s"'`]*assets\/(?:tree-|mountain-)[^\s"'`]*/g) || [])];
console.log('--- JS 里的资源引用 ---');
console.log(jsHits.length ? jsHits.join('\n') : '(无)');

const badJs = jsHits.filter(h => /^https?:/i.test(h) || h.includes('lf-miaoda') || h.includes('feishucdn'));
console.log(badJs.length ? '❌ JS 里有绝对地址（平台会改写 → ORB）' : '✅ JS 里没有绝对地址');

const files2 = files.filter(f => /tree-/.test(f));
console.log('--- 发布产物里的树图 ---');
console.log(files2.join('\n') || '(缺!)');
