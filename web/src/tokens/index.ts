// Design tokens -> CSS custom properties. tokens.json is shared with Swift (read-only here).
import tokens from './tokens.json';
import type { Accent, StickyColor, ThemeKey } from '../bridge/schema';

export const THEME_KEYS: ThemeKey[] = ['paper', 'mist', 'moss', 'dusk', 'terra', 'sakura', 'ocean', 'graphite', 'noir', 'parchment'];
export const ACCENTS: Accent[] = ['blue', 'amber', 'green', 'rose', 'violet', 'teal', 'slate'];
export const STICKIES: StickyColor[] = ['yellow', 'green', 'pink', 'blue', 'violet'];

/** Syntax colors from the prototype (design/v7/index.html `--hl-*`): keyword, string, number, builtin/property, comment. */
export const SYNTAX = {
  light: { k: '#7a3fb8', s: '#b3541e', n: '#1f7a6d', b: '#2f5fd0', c: '#9a958c' },
  dark: { k: '#c79bff', s: '#f0a372', n: '#6fd1c0', b: '#86a8ff', c: '#6f6c67' },
} as const;

/** Find highlight colors: every match, and the current one. Text colors replace syntax colors inside a match. */
export const FIND = {
  light: { hit: '#ffe58a', text: '#1f1d1a', cur: '#ff9f1a', curText: '#1f1d1a' },
  dark: { hit: '#6a4b12', text: '#ffe7b0', cur: '#ffb13d', curText: '#1f1d1a' },
} as const;

/** Every variable `themeVars` produces (without the leading `--`). */
export const THEME_VAR_NAMES = [
  'stage', 'win', 'toolbar', 'side', 'insp', 'paper', 'card', 'accent', 'on-accent',
  'text', 'text2', 'text3', 'line', 'line2', 'hover', 'press', 'codebg', 'menu', 'sel', 'selring',
  ...ACCENTS.map((a) => `c-${a}`), ...STICKIES.map((s) => `sticky-${s}`),
  'hl-k', 'hl-s', 'hl-n', 'hl-b', 'hl-c', 'fh', 'fh-text', 'fh-cur', 'fh-cur-text',
] as const;

type Palette = Record<string, string>;
const themes = tokens.themes as Record<ThemeKey, { light: Palette; dark: Palette }>;

export function isThemeKey(x: unknown): x is ThemeKey { return typeof x === 'string' && x in themes; }

/** CSS custom properties (keys include `--`) for a theme in light or dark appearance. Pure. */
export function themeVars(theme: ThemeKey, dark: boolean): Record<string, string> {
  const t = (themes[theme] ?? themes.paper)[dark ? 'dark' : 'light'];
  const sem = tokens.semantic[dark ? 'dark' : 'light'] as Palette;
  const v: Record<string, string> = {};
  for (const k of ['stage', 'win', 'toolbar', 'side', 'insp', 'paper', 'card', 'accent']) v[`--${k}`] = t[k];
  v['--on-accent'] = t.onAccent || '#fff';
  for (const k of ['text', 'text2', 'text3', 'line', 'line2', 'hover', 'press', 'codebg', 'menu']) v[`--${k}`] = sem[k];
  const pct = (a: number) => `${Math.round(a * 100)}%`;
  v['--sel'] = `color-mix(in srgb, ${t.accent} ${pct(tokens.derived.selAlpha)}, transparent)`;
  v['--selring'] = `color-mix(in srgb, ${t.accent} ${pct(tokens.derived.selRingAlpha)}, transparent)`;
  for (const a of ACCENTS) v[`--c-${a}`] = (tokens.cardAccents as Palette)[a];
  for (const s of STICKIES) v[`--sticky-${s}`] = (tokens.sticky as Palette)[s];
  const hl = SYNTAX[dark ? 'dark' : 'light'];
  for (const [k, c] of Object.entries(hl)) v[`--hl-${k}`] = c;
  const fh = FIND[dark ? 'dark' : 'light'];
  v['--fh'] = fh.hit; v['--fh-text'] = fh.text; v['--fh-cur'] = fh.cur; v['--fh-cur-text'] = fh.curText;
  return v;
}

/** Applies a theme to the page: CSS variables on `root`, `.dark` class and `color-scheme`. */
export function applyTheme(theme: ThemeKey, dark: boolean, root: HTMLElement = document.documentElement): void {
  const vars = themeVars(theme, dark);
  for (const [k, val] of Object.entries(vars)) root.style.setProperty(k, val);
  root.style.colorScheme = dark ? 'dark' : 'light';
  root.classList.toggle('dark', dark);
  root.dataset.theme = theme;
}

export const metrics = tokens.metrics;
