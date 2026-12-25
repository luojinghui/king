// Free text nodes: font size / weight presets and the auto-fit box (width hugs the longest line).
import type { NodeOf } from '../model';
import { plainLines, toHtml } from './richMarkdown';
import { tr } from '../../shared/i18n';

type TextNode = NodeOf<'text'>;

export const TEXT_FONT = '-apple-system,BlinkMacSystemFont,"SF Pro Text","PingFang SC",sans-serif';
export const TEXT_LINE = 1.3;
const SUB_SIZE = 13, SUB_LINE = 1.4, SUB_GAP = 6;

/** Heading presets (标题级别). A node matches a preset when both size and weight agree. */
export const TEXT_LEVELS = [
  { key: 'h1', label: tr('Heading', '大标题'), size: 44, bold: true },
  { key: 'h2', label: tr('Title', '标题'), size: 30, bold: true },
  { key: 'h3', label: tr('Subhead', '小标题'), size: 22, bold: true },
  { key: 'p', label: tr('Body', '正文'), size: 16, bold: false },
] as const;

/** Sizes the −/+ buttons step through. */
export const TEXT_SIZES = [12, 14, 16, 18, 20, 22, 24, 28, 30, 36, 44, 56, 72, 96, 128];
export const TEXT_MIN = 8, TEXT_MAX = 200;

export const textSize = (n: TextNode) => n.size ?? 30;
export const textBold = (n: TextNode) => n.bold ?? true;
export const textLevel = (n: TextNode) => TEXT_LEVELS.find((l) => l.size === textSize(n) && l.bold === textBold(n));

/** Next preset size above / below `cur`. */
export function stepSize(cur: number, dir: 1 | -1): number {
  if (dir > 0) return TEXT_SIZES.find((s) => s > cur) ?? cur;
  return [...TEXT_SIZES].reverse().find((s) => s < cur) ?? cur;
}

let ctx: CanvasRenderingContext2D | null | undefined;
function measure(s: string, size: number, weight: number): number {
  if (ctx === undefined) ctx = typeof document !== 'undefined' ? document.createElement('canvas').getContext('2d') : null;
  if (ctx) {
    ctx.font = `${weight} ${size}px ${TEXT_FONT}`;
    return ctx.measureText(s).width;
  }
  let w = 0; // headless (tests): rough estimate
  for (const ch of s) w += /[\u2e80-\uffff]/.test(ch) ? size : size * 0.56;
  return w;
}

let host: HTMLDivElement | null = null;
/** Lays the node out off-screen with the real styles (headings, list gutters, marks) and reads its size. */
function measureDom(n: TextNode): { w: number; h: number } | null {
  if (typeof document === 'undefined' || !document.body) return null;
  if (!host) {
    host = document.createElement('div');
    host.className = 'cv-node text';
    host.setAttribute('aria-hidden', 'true');
    host.style.cssText = 'left:-100000px;top:0;visibility:hidden;pointer-events:none';
    document.body.appendChild(host);
  }
  host.style.fontSize = `${textSize(n)}px`;
  host.style.fontWeight = textBold(n) ? '600' : '400';
  host.innerHTML = `<div class="rt">${toHtml(n.t || '', true)}</div>`;
  if (n.sub) { const sm = document.createElement('small'); sm.textContent = n.sub; host.appendChild(sm); }
  const r = host.getBoundingClientRect();
  return r.width ? { w: Math.ceil(r.width) + 2, h: Math.ceil(r.height) } : null;
}

const cache = new WeakMap<object, { w: number; h: number }>();
/** Rendered size of a text node (cached per immutable node object). */
export function textBox(n: TextNode): { w: number; h: number } {
  const hit = cache.get(n);
  if (hit) return hit;
  const r = measureDom(n) ?? estimate(n);
  cache.set(n, r);
  return r;
}

function estimate(n: TextNode): { w: number; h: number } {
  const size = textSize(n), weight = textBold(n) ? 600 : 400;
  const lines = plainLines(n.t || '');
  let w = Math.max(size * 0.6, ...lines.map((l) => measure(l, size, weight)));
  let h = lines.length * size * TEXT_LINE;
  if (n.sub) {
    w = Math.max(w, measure(n.sub, SUB_SIZE, 400));
    h += SUB_GAP + SUB_SIZE * SUB_LINE;
  }
  return { w: Math.ceil(w) + 2, h: Math.ceil(h) };
}
