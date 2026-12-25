// App-wide board preferences (Settings › 画板), pushed natively with `board.prefs`.
import { signal } from '@preact/signals';
import type { BoardPrefs } from '../../bridge/schema';
import { setUiLang } from '../../shared/i18n';

export const DEFAULT_PREFS: BoardPrefs = { grid: 'dots', edge: 'curve', mindDir: 'right' };

export const boardPrefs = signal<BoardPrefs>(DEFAULT_PREFS);

/** Merges a (possibly partial / unknown-valued) prefs payload, ignoring values this build doesn't know. */
export function applyPrefs(p: Partial<BoardPrefs>) {
  const cur = boardPrefs.peek();
  const pick = <T extends string>(v: unknown, ok: readonly T[], d: T): T => (ok.includes(v as T) ? (v as T) : d);
  boardPrefs.value = {
    grid: pick(p.grid, ['dots', 'lines', 'none'] as const, cur.grid),
    edge: pick(p.edge, ['curve', 'elbow', 'straight'] as const, cur.edge),
    mindDir: pick(p.mindDir, ['right', 'down', 'outline'] as const, cur.mindDir),
    locale: p.locale === 'zh-Hans' ? 'zh-Hans' : (p.locale === 'en' ? 'en' : cur.locale),
  };
  if (p.locale) setUiLang(p.locale);
}
