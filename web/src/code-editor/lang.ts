// Language resolution for the code editor (pure; see languages.ts for the CodeMirror packs).
export type LangId = 'markdown' | 'html' | 'css' | 'javascript' | 'jsx' | 'typescript' | 'tsx' | 'json' | 'yaml' | 'text';

const BY_NAME: Record<string, LangId> = {
  md: 'markdown', markdown: 'markdown', mdx: 'markdown',
  html: 'html', htm: 'html', xhtml: 'html',
  css: 'css', scss: 'css', less: 'css',
  js: 'javascript', javascript: 'javascript', mjs: 'javascript', cjs: 'javascript',
  jsx: 'jsx', ts: 'typescript', typescript: 'typescript', mts: 'typescript', cts: 'typescript', tsx: 'tsx',
  json: 'json', jsonc: 'json', json5: 'json', kcanvas: 'json', kflow: 'json', webmanifest: 'json',
  yaml: 'yaml', yml: 'yaml',
  txt: 'text', text: 'text', plain: 'text', log: 'text',
};

/** `language` from doc.load wins (file type or language name); otherwise the file extension; else text. */
export function resolveLanguage(language?: string, fileName?: string): LangId {
  const l = language?.trim().toLowerCase();
  if (l && BY_NAME[l]) return BY_NAME[l];
  const ext = fileName?.toLowerCase().match(/\.([a-z0-9]+)$/)?.[1];
  if (ext && BY_NAME[ext]) return BY_NAME[ext];
  return 'text';
}

/** Soft wrap default: prose-like languages wrap, code does not. */
export const defaultSoftWrap = (id: LangId): boolean => id === 'markdown' || id === 'text';
