// In-document find: pure matching plus a DOM highlighter based on the CSS Custom Highlight API
// (no DOM mutation, so it is safe inside ProseMirror). Styles: ::highlight(king-find[-cur]) in base.css.
import type { FindResult } from '../bridge/schema';

/** Start offsets of non-overlapping, case-insensitive matches of `query` in `text`. */
export function findAll(text: string, query: string, caseSensitive = false): number[] {
  if (!query) return [];
  const hay = caseSensitive ? text : text.toLowerCase();
  const needle = caseSensitive ? query : query.toLowerCase();
  const out: number[] = [];
  for (let i = hay.indexOf(needle); i >= 0; i = hay.indexOf(needle, i + needle.length)) out.push(i);
  return out;
}

/** Wraps `index` into [0, count) (so native can step past either end); 0 when there are no matches. */
export function wrapIndex(index: number, count: number): number {
  if (count <= 0) return 0;
  return ((Math.trunc(index) % count) + count) % count;
}

interface HighlightRegistry { set(name: string, h: unknown): void; delete(name: string): void }
const registry = (): HighlightRegistry | null =>
  (typeof CSS !== 'undefined' && (CSS as unknown as { highlights?: HighlightRegistry }).highlights) || null;
const HighlightCtor = (): (new (...r: Range[]) => unknown) | null =>
  (globalThis as unknown as { Highlight?: new (...r: Range[]) => unknown }).Highlight || null;

export class DomFinder {
  private query = '';
  private index = 0;
  constructor(private root: () => Element | null, private skip: (el: Element) => boolean = () => false) {}

  get active(): boolean { return !!this.query; }

  run(query: string, index: number, scroll = true): FindResult {
    this.query = query;
    const ranges = this.collect();
    const i = wrapIndex(index, ranges.length);
    this.index = i;
    this.paint(ranges, i);
    if (scroll && ranges[i]) scrollRangeIntoThird(ranges[i]);
    return { count: ranges.length, index: i };
  }

  /** Re-highlight after the content changed, without scrolling. */
  refresh(): FindResult | null { return this.query ? this.run(this.query, this.index, false) : null; }

  clear(): void {
    this.query = ''; this.index = 0;
    const reg = registry();
    reg?.delete('king-find'); reg?.delete('king-find-cur');
  }

  private collect(): Range[] {
    const root = this.root();
    if (!root || !this.query) return [];
    const ranges: Range[] = [];
    const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, {
      acceptNode: (n) => {
        const p = n.parentElement;
        return p && this.skip(p) ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT;
      },
    });
    for (let n = walker.nextNode(); n; n = walker.nextNode()) {
      for (const off of findAll(n.nodeValue || '', this.query)) {
        const r = document.createRange();
        r.setStart(n, off); r.setEnd(n, off + this.query.length);
        ranges.push(r);
      }
    }
    return ranges;
  }

  private paint(ranges: Range[], cur: number): void {
    const reg = registry(); const H = HighlightCtor();
    if (!reg || !H) return;
    reg.set('king-find', new H(...ranges.filter((_, k) => k !== cur)));
    if (ranges[cur]) reg.set('king-find-cur', new H(ranges[cur])); else reg.delete('king-find-cur');
  }
}

/** Scrolls so the range sits at one third of the viewport height (spec/v7/05-find-open.md §1.2). */
export function scrollRangeIntoThird(r: Range, scroller?: HTMLElement): void {
  const rect = r.getBoundingClientRect();
  if (scroller) {
    const box = scroller.getBoundingClientRect();
    scroller.scrollTo({ top: scroller.scrollTop + rect.top - box.top - box.height / 3, behavior: 'smooth' });
  } else {
    window.scrollTo({ top: window.scrollY + rect.top - window.innerHeight / 3, behavior: 'smooth' });
  }
}
