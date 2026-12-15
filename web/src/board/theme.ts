// Applies design tokens (src/tokens/tokens.json) as CSS variables with the prototype's names.
import tokens from '../tokens/tokens.json';
import type { Accent, StickyColor, ThemeKey } from '../bridge/schema';

type Palette = Record<string, string>;
interface Tokens {
  themes: Record<string, { light: Palette; dark: Palette }>;
  semantic: { light: Palette; dark: Palette };
  cardAccents: Record<Accent, string>;
  sticky: Record<StickyColor, string>;
  derived: { selAlpha: number; selRingAlpha: number };
}
const T = tokens as unknown as Tokens;

export const ACCENTS: Record<Accent, string> = T.cardAccents;
export const ACCENT_KEYS = Object.keys(ACCENTS) as Accent[];
export const STICKY: Record<StickyColor, string> = T.sticky;
export const STICKY_KEYS = Object.keys(STICKY) as StickyColor[];
export const accentHex = (a: string | undefined, fallback: Accent = 'slate') => ACCENTS[a as Accent] ?? ACCENTS[fallback];

const EXTRA = {
  light: {
    shadow: '0 1px 2px rgba(40,30,20,.06),0 4px 14px rgba(40,30,20,.06)',
    'shadow-h': '0 2px 4px rgba(40,30,20,.06),0 16px 34px rgba(40,30,20,.13)',
    'hl-k': '#7a3fb8', 'hl-s': '#b3541e', 'hl-n': '#1f7a6d', 'hl-b': '#2f5fd0', 'hl-c': '#9a958c',
  },
  dark: {
    shadow: '0 0 0 .5px rgba(255,255,255,.03) inset,0 1px 2px rgba(0,0,0,.3)',
    'shadow-h': '0 0 0 .5px rgba(255,255,255,.06) inset,0 14px 32px rgba(0,0,0,.5)',
    'hl-k': '#c79bff', 'hl-s': '#f0a372', 'hl-n': '#6fd1c0', 'hl-b': '#86a8ff', 'hl-c': '#6f6c67',
  },
};

/** CSS variable map for a theme/appearance (pure; used by tests and applyTheme). */
export function themeVars(theme: ThemeKey, dark: boolean): Record<string, string> {
  const mode = dark ? 'dark' : 'light';
  const pal = (T.themes[theme] ?? T.themes.paper)[mode];
  const vars: Record<string, string> = {};
  for (const [k, v] of Object.entries(T.semantic[mode])) vars[k] = v;
  for (const [k, v] of Object.entries(pal)) vars[k === 'onAccent' ? 'on-accent' : k] = v;
  if (!pal.onAccent) vars['on-accent'] = '#fff';
  Object.assign(vars, EXTRA[mode]);
  vars.sel = `color-mix(in srgb,var(--accent) ${Math.round(T.derived.selAlpha * 100)}%,transparent)`;
  vars.selring = `color-mix(in srgb,var(--accent) ${Math.round(T.derived.selRingAlpha * 100)}%,transparent)`;
  return vars;
}

export function applyTheme(theme: ThemeKey, dark: boolean, el: HTMLElement = document.documentElement): void {
  for (const [k, v] of Object.entries(themeVars(theme, dark))) el.style.setProperty(`--${k}`, v);
  document.body.classList.toggle('dark', dark);
  el.style.colorScheme = dark ? 'dark' : 'light';
}
