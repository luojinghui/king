// Board-local types and bridge extensions (additive to src/bridge/schema.ts, see report / PROTOCOL notes).
import type { Accent, BoardNode, CardData, FileRef, MindDir, ShapeKind, StickyColor, TodoItem } from '../bridge/schema';

export interface Box { x: number; y: number; w: number; h: number }
export interface Pt { x: number; y: number }

export type NodeKind = BoardNode['k'];
export type NodeOf<K extends NodeKind> = Extract<BoardNode, { k: K }>;
export type RegionNode = NodeOf<'mind'> | NodeOf<'flow'> | NodeOf<'seq'>;
export type RefNode = NodeOf<'card'> | NodeOf<'html'>;

export const KNOWN_KINDS: readonly NodeKind[] = ['frame', 'idea', 'text', 'sticky', 'card', 'html', 'mind', 'flow', 'seq', 'shape', 'todo'];
export const isKnown = (n: { k: string }): n is BoardNode => (KNOWN_KINDS as readonly string[]).includes(n.k);
export const isRegion = (n: BoardNode): n is RegionNode => n.k === 'mind' || n.k === 'flow' || n.k === 'seq';
export const isRef = (n: BoardNode): n is RefNode => n.k === 'card' || n.k === 'html';
/** Nodes that show as navigation chips and count as "groups" (frames + diagram regions). */
export const isGroup = (n: BoardNode) => n.k === 'frame' || isRegion(n);

export type Tool = 'select' | 'hand' | 'frame' | 'sticky' | 'text' | 'link' | 'mind' | 'flow' | 'seq' | 'shape' | 'todo';
export const PLACE_TOOLS: readonly Tool[] = ['frame', 'sticky', 'text', 'mind', 'flow', 'seq', 'shape', 'todo'];
/** Nodes whose text is edited in place (double click, ↩ / F2). */
export const TEXT_KINDS: readonly NodeKind[] = ['sticky', 'text', 'idea', 'shape'];

export type NodePatch = Partial<{
  title: string; color: Accent | StickyColor; dir: MindDir; t: string; sub: string; w: number; h: number; collapsed: boolean;
  shape: ShapeKind; items: TodoItem[]; size: number; bold: boolean;
}>;

// ---------- extensions (native -> web) ----------
export type BoardExtIn =
  /** Layers panel click: select (and optionally fit camera to) nodes. */
  | { v: 1; type: 'board.select'; ids: string[]; fit?: boolean }
  /** Inspector property edits (title, color, mind layout, text). Undoable. */
  | { v: 1; type: 'board.updateNode'; id: string; patch: NodePatch }
  | { v: 1; type: 'board.setTool'; tool: Tool }
  | { v: 1; type: 'board.drawer'; open: boolean; scope?: 'library' | 'project'; query?: string };

// ---------- extensions (web -> native) ----------
export type BoardExtOut =
  /** Missing / trashed reference card actions handled natively. */
  | { v: 1; type: 'board.refAction'; ref: FileRef; action: 'relocate' | 'restore' }
  /** Clipboard fallback (e.g. mind map exported as Markdown outline). */
  | { v: 1; type: 'board.copyText'; text: string };

export type CardMap = Record<string, CardData>;
