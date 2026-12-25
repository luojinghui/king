import { describe, it, expect } from 'vitest';
import { THEME_KEYS, THEME_VAR_NAMES, themeVars, isThemeKey } from '../src/tokens';
import tokens from '../src/tokens/tokens.json';

describe('tokens → CSS variables', () => {
  it('covers every theme in tokens.json', () => {
    expect(new Set(THEME_KEYS)).toEqual(new Set(Object.keys(tokens.themes)));
    expect(THEME_KEYS).toHaveLength(10);
  });

  for (const theme of THEME_KEYS) {
    for (const dark of [false, true]) {
      it(`${theme} ${dark ? 'dark' : 'light'} defines every variable`, () => {
        const v = themeVars(theme, dark);
        for (const name of THEME_VAR_NAMES) {
          expect(v[`--${name}`], `--${name}`).toBeTruthy();
        }
        expect(Object.keys(v)).toHaveLength(THEME_VAR_NAMES.length);
        const pal = (tokens.themes as unknown as Record<string, Record<string, Record<string, string>>>)[theme][dark ? 'dark' : 'light'];
        expect(v['--win']).toBe(pal.win);
        expect(v['--accent']).toBe(pal.accent);
        expect(v['--sel']).toContain(pal.accent);
        expect(v['--sel']).toContain('13%');
        expect(v['--selring']).toContain('62%');
        expect(v['--text']).toBe(tokens.semantic[dark ? 'dark' : 'light'].text);
      });
    }
  }

  it('graphite dark uses dark text on its light accent', () => {
    expect(themeVars('graphite', true)['--on-accent']).toBe('#111');
    expect(themeVars('paper', true)['--on-accent']).toBe('#fff');
  });

  it('card accents and stickies are theme-independent', () => {
    expect(themeVars('ocean', true)['--c-blue']).toBe(themeVars('paper', false)['--c-blue']);
    expect(themeVars('ocean', true)['--sticky-yellow']).toBe(tokens.sticky.yellow);
  });

  it('find highlights keep readable text contrast in both appearances', () => {
    const lum = (hex: string) => {
      const [r, g, b] = [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16) / 255)
        .map((c) => (c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4));
      return 0.2126 * r + 0.7152 * g + 0.0722 * b;
    };
    const contrast = (a: string, b: string) => {
      const [hi, lo] = [lum(a), lum(b)].sort((x, y) => y - x);
      return (hi + 0.05) / (lo + 0.05);
    };
    for (const dark of [false, true]) {
      const v = themeVars('paper', dark);
      expect(contrast(v['--fh'], v['--fh-text'])).toBeGreaterThan(4.5);
      expect(contrast(v['--fh-cur'], v['--fh-cur-text'])).toBeGreaterThan(4.5);
    }
  });

  it('validates theme keys', () => {
    expect(isThemeKey('dusk')).toBe(true);
    expect(isThemeKey('neon')).toBe(false);
  });
});
