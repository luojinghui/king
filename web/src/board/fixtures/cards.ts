// Dev/test CardData + files.list fixtures mirroring the prototype library (design/v7/index.html buildData).
import type { Accent, CardData, FileListItem, FileRef, FileType } from '../../bridge/schema';
import { refKey } from '../../bridge/schema';

// SVG stand-ins for the prototype's CSS "art" gradients (native supplies real king-asset:// thumbnails).
const ART: Record<string, string> = {
  dusk: `<defs><linearGradient id="b" x1="0" y1="0" x2=".3" y2="1"><stop offset="0" stop-color="#3b4677"/><stop offset=".55" stop-color="#7a5a8c"/><stop offset="1" stop-color="#e9a18a"/></linearGradient>
<radialGradient id="s" cx=".72" cy=".38" r=".32"><stop offset="0" stop-color="#ffe3b0"/><stop offset=".48" stop-color="#ffb877"/><stop offset="1" stop-color="#ffb877" stop-opacity="0"/></radialGradient>
<radialGradient id="r" cx=".1" cy="1.1" r=".9"><stop offset="0" stop-color="#e2788b"/><stop offset="1" stop-color="#e2788b" stop-opacity="0"/></radialGradient></defs>
<rect width="300" height="200" fill="url(#b)"/><rect width="300" height="200" fill="url(#r)"/><ellipse cx="216" cy="76" rx="120" ry="100" fill="url(#s)"/>`,
  sea: `<defs><linearGradient id="b" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#9cc8f2"/><stop offset=".55" stop-color="#5b8def"/><stop offset="1" stop-color="#28418a"/></linearGradient>
<radialGradient id="s" cx=".25" cy=".3" r=".3"><stop offset="0" stop-color="#fff8e1"/><stop offset="1" stop-color="#fff8e1" stop-opacity="0"/></radialGradient>
<radialGradient id="t" cx=".8" cy="1" r=".6"><stop offset="0" stop-color="#3aa7a3"/><stop offset="1" stop-color="#3aa7a3" stop-opacity="0"/></radialGradient></defs>
<rect width="300" height="200" fill="url(#b)"/><rect width="300" height="200" fill="url(#t)"/><rect width="300" height="200" fill="url(#s)"/>`,
  sand: `<defs><linearGradient id="b" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#f3dcc0"/><stop offset="1" stop-color="#e8b98d"/></linearGradient>
<radialGradient id="s" cx=".7" cy=".3" r=".22"><stop offset="0" stop-color="#fff6e0"/><stop offset="1" stop-color="#fff6e0" stop-opacity="0"/></radialGradient>
<radialGradient id="g" cx=".5" cy="1.1" r=".6"><stop offset="0" stop-color="#c98d5a"/><stop offset="1" stop-color="#c98d5a" stop-opacity="0"/></radialGradient></defs>
<rect width="300" height="200" fill="url(#b)"/><rect width="300" height="200" fill="url(#g)"/><rect width="300" height="200" fill="url(#s)"/>`,
  ink: `<defs><linearGradient id="b" x1="0" y1="0" x2=".4" y2="1"><stop offset="0" stop-color="#1f2433"/><stop offset=".6" stop-color="#3a3550"/><stop offset="1" stop-color="#6b4f5e"/></linearGradient>
<radialGradient id="s" cx=".62" cy=".42" r=".28"><stop offset="0" stop-color="#f6e7c8"/><stop offset="1" stop-color="#f6e7c8" stop-opacity="0"/></radialGradient></defs>
<rect width="300" height="200" fill="url(#b)"/><rect width="300" height="200" fill="url(#s)"/>`,
  bloom: `<defs><linearGradient id="b" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#f9d9cf"/><stop offset="1" stop-color="#d9c3f2"/></linearGradient>
<radialGradient id="s" cx=".3" cy=".35" r=".35"><stop offset="0" stop-color="#fff2f4"/><stop offset="1" stop-color="#fff2f4" stop-opacity="0"/></radialGradient>
<radialGradient id="r" cx=".75" cy=".7" r=".5"><stop offset="0" stop-color="#e2788b"/><stop offset="1" stop-color="#e2788b" stop-opacity="0"/></radialGradient></defs>
<rect width="300" height="200" fill="url(#b)"/><rect width="300" height="200" fill="url(#r)"/><rect width="300" height="200" fill="url(#s)"/>`,
};
export const artURL = (k: keyof typeof ART | string) =>
  `data:image/svg+xml;charset=utf-8,${encodeURIComponent(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 300 200" preserveAspectRatio="xMidYMid slice">${ART[k] ?? ART.sand}</svg>`)}`;

export const LANDING = `<!doctype html><html><body style="margin:0;font-family:-apple-system,PingFang SC,sans-serif">
<div style="height:150px;padding:28px 26px;color:#fff;background:radial-gradient(40% 60% at 75% 40%,#ffd9a0,transparent 60%),linear-gradient(160deg,#3b4677,#8a5d8f 60%,#e9a18a)">
<div style="font:600 26px -apple-system,BlinkMacSystemFont,sans-serif">Write slower.</div><div style="opacity:.85;font-size:13px;margin-top:6px">A quiet place for your documents.</div>
<button onclick="this.textContent='已点击 ✓'" style="margin-top:14px;border:0;border-radius:8px;padding:6px 12px;background:#fff;color:#333;font-weight:600">开始使用</button></div>
<div style="display:flex;gap:10px;padding:14px 26px"><div style="flex:1;height:60px;border-radius:8px;background:#f2efea"></div><div style="flex:1;height:60px;border-radius:8px;background:#f2efea"></div><div style="flex:1;height:60px;border-radius:8px;background:#f2efea"></div></div></body></html>`;
const landingURL = `data:text/html;charset=utf-8,${encodeURIComponent(LANDING)}`;

const TOKENS = `{
  "color": {
    "accent": "#3c6ff0",
    "paper": "#fffdf9",
    "ink": "#1f1d1a"
  },
  "radius": { "card": 14, "menu": 10 },
  "grid": { "min": 196, "gap": 20 },
  "motion": { "lift": 3, "ease": true }
}`;

const lib = (id: string, path: string): FileRef => ({ scope: 'library', id, path });
const prj = (project: string, path: string): FileRef => ({ scope: 'project', project, path });
const card = (ref: FileRef, type: FileType, accent: Accent, relTime: string, o: Partial<CardData> = {}): CardData => {
  const name = ref.path.split('/').pop()!;
  return { ref, name, title: name.replace(/\.md$/, ''), type, accent, pinned: false, modified: '2026-12-13T10:00:00Z', relTime, ...o };
};

export const CARDS: CardData[] = [
  card(lib('L-v7plan', '产品设计/2026/v7 改造方案.md'), 'md', 'blue', '25 分钟前', {
    title: 'v7 改造方案', pinned: true, coverURL: artURL('dusk'),
    excerpt: '从「文件查看器」转向「文档管理与创作」。目录是空间，文档是卡片，打开卡片才进入阅读或编辑。 核心对象从「打开的文件」变为一个「文库」',
  }),
  card(lib('L-sucai', '产品设计/2026/素材'), 'folder', 'rose', '昨天', { childCount: 4, childThumbs: [artURL('dusk'), artURL('sand'), artURL('ink')] }),
  card(lib('L-landing', '产品设计/2026/landing.html'), 'html', 'rose', '3 天前', { htmlURL: landingURL }),
  card(lib('L-tokens', '产品设计/2026/tokens.json'), 'json', 'violet', '昨天', { codeSnippet: TOKENS }),
  card(lib('L-arch', '产品设计/2026/架构说明.pdf'), 'pdf', 'rose', '昨天'),
  card(lib('L-talk', '产品设计/2026/调研/访谈录音整理.txt'), 'txt', 'violet', '3 天前', {
    codeSnippet: '00:00 开场\n02:15 当前工作流\n08:40 痛点：文件找不到\n12:30 期望：像整理书架一样整理文档',
  }),
  card(prj('P-xy-web', 'docs/设计规范.md'), 'md', 'blue', '15 小时前', {
    title: '设计规范', projectName: 'xy-web', excerpt: '颜色 主色 #3c6ff0，辅助色按语义区分。 间距 4 / 8 / 12 / 16 / 24 / 32 的节奏。 圆角 卡片 14，菜单 10，按钮 8。',
  }),
];
export const CARD_MAP: Record<string, CardData> = Object.fromEntries(CARDS.map((c) => [refKey(c.ref), c]));

// files.list fixtures (group = containing folder path).
const L = (path: string, type: FileType, accent: Accent): FileListItem => {
  const parts = path.split('/');
  return { ref: lib(`L-${path}`, path), name: parts.pop()!, type, accent, group: parts.join(' / ') || '文库' };
};
const PR = (project: string, path: string, type: FileType, accent: Accent): FileListItem => {
  const parts = path.split('/');
  return { ref: prj(`P-${project}`, path), name: parts.pop()!, type, accent, group: [project, ...parts].join(' / ') };
};

export const LIBRARY_FILES: FileListItem[] = [
  L('产品设计/2026/调研/用户访谈 01.md', 'md', 'teal'), L('产品设计/2026/调研/竞品分析.md', 'md', 'violet'), L('产品设计/2026/调研/访谈录音整理.txt', 'txt', 'violet'),
  L('产品设计/2026/素材/moodboard.png', 'png', 'slate'), L('产品设计/2026/素材/暖色参考.png', 'png', 'blue'), L('产品设计/2026/素材/夜读.png', 'png', 'amber'), L('产品设计/2026/素材/花.png', 'png', 'violet'),
  L('产品设计/2026/v7 改造方案.md', 'md', 'blue'), L('产品设计/2026/产品构思.kcanvas', 'canvas', 'amber'), L('产品设计/2026/路线规划.kflow', 'flow', 'violet'),
  L('产品设计/2026/交互细节.md', 'md', 'green'), L('产品设计/2026/架构说明.pdf', 'pdf', 'rose'), L('产品设计/2026/tokens.json', 'json', 'violet'),
  L('产品设计/2026/card.js', 'js', 'amber'), L('产品设计/2026/landing.html', 'html', 'rose'), L('产品设计/2026/海报草图.png', 'png', 'violet'),
  L('产品设计/归档/v6 回顾.md', 'md', 'green'), L('产品设计/设计原则.md', 'md', 'amber'),
  L('读书笔记/设计心理学.md', 'md', 'green'), L('读书笔记/写给大家看的设计书.md', 'md', 'rose'),
  L('随笔/冬日.md', 'md', 'violet'), L('随笔/关于慢.md', 'md', 'amber'), L('欢迎使用 King.md', 'md', 'teal'),
].map((f) => (CARDS.find((c) => c.ref.scope === 'library' && c.ref.path === f.ref.path) ? { ...f, ref: CARDS.find((c) => c.ref.scope === 'library' && c.ref.path === f.ref.path)!.ref } : f));

export const PROJECT_FILES: FileListItem[] = [
  PR('xy-web', 'docs/设计规范.md', 'md', 'blue'), PR('xy-web', 'docs/api.json', 'json', 'violet'), PR('xy-web', 'docs/架构说明.pdf', 'pdf', 'violet'), PR('xy-web', 'docs/会议流程.md', 'md', 'rose'),
  PR('xy-web', 'src/components/Button.js', 'js', 'blue'), PR('xy-web', 'src/components/Card.js', 'js', 'amber'), PR('xy-web', 'src/pages/index.html', 'html', 'violet'),
  PR('xy-web', 'src/styles/theme.css', 'css', 'rose'), PR('xy-web', 'public/logo.png', 'png', 'slate'), PR('xy-web', 'public/banner.png', 'png', 'blue'),
  PR('xy-web', 'README.md', 'md', 'slate'), PR('xy-web', 'package.json', 'json', 'blue'), PR('xy-web', 'CHANGELOG.txt', 'txt', 'rose'),
  PR('brand-assets', 'logo/mark.png', 'png', 'blue'), PR('brand-assets', 'logo/mark-dark.png', 'png', 'amber'),
  PR('brand-assets', '品牌手册.md', 'md', 'blue'), PR('brand-assets', '品牌手册.pdf', 'pdf', 'blue'), PR('brand-assets', '主视觉.png', 'png', 'violet'),
];

const ARTS = ['dusk', 'sea', 'sand', 'ink', 'bloom'];
/** Mock `asset.resolve`: known fixtures, else a synthesized card for the ref. */
export function resolveCard(ref: FileRef): CardData {
  const k = refKey(ref);
  if (CARD_MAP[k]) return CARD_MAP[k];
  const item = [...LIBRARY_FILES, ...PROJECT_FILES].find((f) => refKey(f.ref) === k);
  const type = item?.type ?? 'other';
  const h = [...ref.path].reduce((a, c) => a + c.charCodeAt(0), 0);
  return card(ref, type, item?.accent ?? 'slate', '刚刚', {
    ...(type === 'md' ? { excerpt: '（示例摘要）这是一份从引入面板放入画板的文档。' } : {}),
    ...(type === 'png' ? { thumbURL: artURL(ARTS[h % ARTS.length]) } : {}),
    ...(type === 'html' ? { htmlURL: landingURL } : {}),
    ...(['json', 'js', 'css'].includes(type) ? { codeSnippet: TOKENS } : {}),
    ...(ref.scope === 'project' ? { projectName: item?.group.split(' / ')[0] } : {}),
  });
}
