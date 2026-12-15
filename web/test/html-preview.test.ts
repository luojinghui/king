import { describe, it, expect } from 'vitest';
import { debounce, throttle, type Timers } from '../src/shared/debounce';
import { buildSrcdoc, clampSplit, splitFromPointer, wantsSplit, PREVIEW_DELAY_MS } from '../src/shared/html-preview';

/** Manual clock: timers fire only when `tick` advances past them. */
function clock() {
  let now = 0; let seq = 0;
  const pending = new Map<number, { at: number; fn: () => void }>();
  const timers: Timers = {
    set: (fn, ms) => { const id = ++seq; pending.set(id, { at: now + ms, fn }); return id; },
    clear: (h) => { pending.delete(h as number); },
  };
  const tick = (ms: number) => {
    const end = now + ms;
    for (;;) {
      const next = [...pending.entries()].filter(([, t]) => t.at <= end).sort((a, b) => a[1].at - b[1].at)[0];
      if (!next) break;
      pending.delete(next[0]); now = next[1].at; next[1].fn();
    }
    now = end;
  };
  return { timers, tick, size: () => pending.size };
}

describe('preview debounce (300 ms after typing stops)', () => {
  it('refreshes once, 300 ms after the last keystroke, with the latest text', () => {
    const c = clock(); const renders: string[] = [];
    const schedule = debounce((html: string) => renders.push(html), PREVIEW_DELAY_MS, c.timers);
    expect(PREVIEW_DELAY_MS).toBe(300);
    schedule('<p>a'); c.tick(100);
    schedule('<p>ab'); c.tick(299);
    expect(renders).toEqual([]);
    schedule('<p>abc'); c.tick(299);
    expect(renders).toEqual([]);
    c.tick(1);
    expect(renders).toEqual(['<p>abc']);
    c.tick(1000);
    expect(renders).toHaveLength(1);
  });

  it('cancel drops and flush runs the pending refresh', () => {
    const c = clock(); const renders: string[] = [];
    const schedule = debounce((html: string) => renders.push(html), 300, c.timers);
    schedule('x'); schedule.cancel(); c.tick(500);
    expect(renders).toEqual([]);
    schedule('y'); expect(schedule.pending()).toBe(true);
    schedule.flush();
    expect(renders).toEqual(['y']);
    expect(schedule.pending()).toBe(false);
    schedule.flush();
    expect(renders).toEqual(['y']);
  });

  it('throttle reports the first and the last call of a burst', () => {
    const c = clock(); const seen: number[] = [];
    const f = throttle((n: number) => seen.push(n), 250, c.timers);
    f(1); f(2); f(3); c.tick(250); c.tick(250); f(4);
    expect(seen).toEqual([1, 3, 4]);
  });
});

describe('buildSrcdoc', () => {
  it('injects base + link script right after <head>', () => {
    const out = buildSrcdoc('<!doctype html><html><head><title>t</title></head><body>x</body></html>', { baseURL: 'king-asset://file/1/' });
    expect(out.startsWith('<!doctype html><html><head><base href="king-asset://file/1/"><script>')).toBe(true);
    expect(out).toContain('kingPreviewLink');
    expect(out.endsWith('<title>t</title></head><body>x</body></html>')).toBe(true);
  });
  it('falls back to <html>, then the doctype, then the start', () => {
    expect(buildSrcdoc('<html lang="en"><body>x')).toMatch(/^<html lang="en"><script>/);
    expect(buildSrcdoc('<!DOCTYPE html><p>x')).toMatch(/^<!DOCTYPE html><script>/);
    expect(buildSrcdoc('<p>x</p>')).toMatch(/^<script>.*<p>x<\/p>$/);
  });
  it('escapes the base URL', () => {
    expect(buildSrcdoc('<p>', { baseURL: 'a"b' })).toContain('<base href="a&quot;b">');
  });
});

describe('split helpers', () => {
  it('clamps the divider between 20% and 80%', () => {
    expect(clampSplit(0.1)).toBe(0.2);
    expect(clampSplit(0.95)).toBe(0.8);
    expect(clampSplit(NaN)).toBe(0.5);
    expect(splitFromPointer(300, 100, 800)).toBe(0.25);
    expect(splitFromPointer(0, 0, 0)).toBe(0.5);
  });
  it('uses split mode only for html while editing', () => {
    expect(wantsSplit('html', true)).toBe(true);
    expect(wantsSplit('html', false)).toBe(false);
    expect(wantsSplit('css', true)).toBe(false);
  });
});
