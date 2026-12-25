// Editor-track message extensions (bridge v1, additive). Kept out of the NativeToWeb union in schema.ts
// so existing exhaustive switches elsewhere stay valid. Documented in PROTOCOL.md.

/** Live editor options (any subset). */
export interface EditorOptionsMessage {
  v: 1; type: 'editor.options';
  softWrap?: boolean; readingWidth?: number; centered?: boolean; formatOnView?: boolean;
  /** md: extra scroll room (px) below the text for native UI floating over the page (the AI input). */
  bottomInset?: number;
}

/** Commands native menus forward to the focused editor (menu key equivalents may never reach the page). */
export type EditorCommand = 'format' | 'undo' | 'redo' | 'find' | 'replace' | 'selectAll' | 'save' | 'focus';
export interface EditorCommandMessage { v: 1; type: 'editor.command'; command: EditorCommand }

/** Diff surface (spec/v7/12-git.md §3): a whole-file diff as one text plus one kind char per line. */
export type DiffMode = 'full' | 'changes';
export interface DiffLoadMessage {
  v: 1; type: 'diff.load'; id: string;
  /** Every line of both versions in order, joined by '\n'. */
  text: string;
  /** One char per line: ' ' context, '+' added, '-' deleted. */
  kinds: string;
  language?: string; fileName: string; mode: DiffMode; theme: string; dark: boolean; zoom: number;
  locale?: 'en' | 'zh-Hans';
  /** Keep the scroll position (reload of the same file). */
  keepScroll?: boolean;
}
export interface DiffSetModeMessage { v: 1; type: 'diff.setMode'; mode: DiffMode }
/** Moves to the previous (-1) / next (1) change; reply: DiffState. */
export interface DiffStepMessage { v: 1; type: 'diff.step'; dir: 1 | -1 }
/** Reply to diff.step / posted as `diff.state` when the current change or count changes. `atEnd`: step went past the last change. */
export interface DiffState { index: number; total: number; atEnd?: boolean; atStart?: boolean }

export type EditorNativeToWeb = EditorOptionsMessage | EditorCommandMessage | DiffLoadMessage | DiffSetModeMessage | DiffStepMessage;

/** Fallback reply for id-correlated requests (only when postMessage does not return a Promise). */
export interface ReplyMessage { v: 1; type: 'reply'; reqId: number; ok: boolean; result?: unknown; error?: string }
