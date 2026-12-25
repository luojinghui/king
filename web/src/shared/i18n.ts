// UI language pushed from native (`doc.load.locale` / `board.prefs.locale`). Default English.
import { signal } from '@preact/signals';

export type UiLang = 'en' | 'zh-Hans';

export const uiLang = signal<UiLang>('en');

export function setUiLang(v: unknown) {
  uiLang.value = v === 'zh-Hans' ? 'zh-Hans' : 'en';
}

/** Picks English or Chinese. English is the source copy. */
export function tr(en: string, zh: string): string {
  return uiLang.value === 'zh-Hans' ? zh : en;
}
