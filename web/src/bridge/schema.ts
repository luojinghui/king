// King native <-> web bridge protocol, version 1. Source of truth for message shapes.
// Spec: spec/v7/10-architecture.md §6, board format: spec/v7/09-data.md §4.
// Transport: web -> native via `webkit.messageHandlers.king.postMessage(msg)` (WKScriptMessageHandlerWithReply,
// returns a Promise for requests); native -> web via `window.king.receive(msg)` (callAsyncJavaScript).

export const BRIDGE_VERSION = 1 as const;

export type ThemeKey = 'paper' | 'mist' | 'moss' | 'dusk' | 'terra' | 'sakura' | 'ocean' | 'graphite' | 'noir' | 'parchment';
export type Accent = 'blue' | 'amber' | 'green' | 'rose' | 'violet' | 'teal' | 'slate';
export type StickyColor = 'yellow' | 'green' | 'pink' | 'blue' | 'violet';
export type FileType = 'folder' | 'md' | 'json' | 'js' | 'css' | 'html' | 'png' | 'pdf' | 'canvas' | 'flow' | 'txt' | 'other';
export type DocKind = 'markdown' | 'code' | 'board';

// ---------- shared value types ----------

/** Reference to a file. Library refs key by stable UUID (path is a hint); project refs by project id + relative path. */
export type FileRef =
  | { scope: 'library'; id: string; path: string }
  | { scope: 'project'; project: string; path: string };

/** Everything needed to draw the shared Card (spec/v7/02-library.md §3) inside a board. Produced natively. */
export interface CardData {
  ref: FileRef;
  name: string;
  title: string;            // markdown H1 or file name
  type: FileType;
  accent: Accent;
  pinned: boolean;
  modified: string;         // ISO date
  relTime: string;          // localized relative time, e.g. "25 分钟前"
  excerpt?: string;         // md/txt summary
  codeSnippet?: string;     // first lines for json/js/css/txt
  thumbURL?: string;        // king-asset://thumb/<id> (image, pdf first page, html snapshot, board preview)
  coverURL?: string;        // md cover
  emoji?: string;
  childCount?: number;      // folders
  childThumbs?: string[];   // up to 3 folder papers
  projectName?: string;     // set when ref.scope === 'project' (source badge)
  missing?: 'missing' | 'trashed';
  htmlURL?: string;         // html files: king-asset://file/<id> for live iframe
}

export interface FileListItem { ref: FileRef; name: string; type: FileType; accent: Accent; group: string }

// ---------- board document (.kcanvas / .kflow) ----------

export interface Camera { x: number; y: number; z: number }
export type MindDir = 'right' | 'down' | 'outline';
export interface MindTopic { id: string; t: string; c: MindTopic[]; collapsed?: boolean }
export type FlowNodeKind = 'start' | 'end' | 'proc' | 'dec';
export type Side = 'l' | 'r' | 't' | 'b';
export interface FlowNode { id: string; k: FlowNodeKind; x: number; y: number; w: number; h: number; t: string }
/** [from, fromSide, to, toSide, label?] */
export type FlowEdge = [string, Side, string, Side, string?];
/** [fromParticipant, toParticipant, label, isReturn?] */
export type SeqMsg = [number, number, string, boolean?];

interface NodeBase { id: string; x: number; y: number }
export type InkColor = 'ink' | 'blue' | 'violet' | 'green' | 'red' | 'orange' | 'yellow' | 'pink';
export type InkPoint = [number, number];
export interface InkStyle { brush: 'pen' | 'marker'; color: InkColor; width: number; opacity: number }
export interface InkNode extends NodeBase, InkStyle { k: 'ink'; points: InkPoint[] }

export type BoardNode =
  | InkNode
  | (NodeBase & { k: 'frame'; w: number; h: number; title: string; color: Accent; collapsed?: boolean })
  | (NodeBase & { k: 'idea'; t: string; sub?: string })
  | (NodeBase & { k: 'text'; t: string; sub?: string; w?: number; size?: number; bold?: boolean; color?: Accent })
  | (NodeBase & { k: 'sticky'; t: string; color: StickyColor; w?: number; h?: number })
  | (NodeBase & { k: 'card'; ref: FileRef; w?: number; h?: number })
  | (NodeBase & { k: 'html'; ref: FileRef; w?: number; h?: number })
  | (NodeBase & { k: 'mind'; title: string; dir: MindDir; color?: Accent; tree: MindTopic; w?: number; h?: number })
  | (NodeBase & { k: 'flow'; title: string; color?: Accent; flow: { nodes: FlowNode[]; edges: FlowEdge[] }; w?: number; h?: number })
  | (NodeBase & { k: 'seq'; title: string; color?: Accent; seq: { parts: string[]; msgs: SeqMsg[]; colors?: Accent[] }; w?: number; h?: number })
  | (NodeBase & { k: 'shape'; shape: ShapeKind; w: number; h: number; t: string; color?: Accent })
  | (NodeBase & { k: 'todo'; title: string; items: TodoItem[]; w?: number; color?: Accent });

/** One row of a to-do list node. */
export interface TodoItem { id: string; t: string; done?: boolean }

/** Whiteboard shapes (spec/v7/06-canvas.md §3 形状). */
export type ShapeKind = 'rect' | 'round' | 'ellipse' | 'diamond';
/** Files the board can create next to itself (`files.create`). */
export type NewFileKind = 'md' | 'json' | 'canvas';

export interface BoardEdge { id: string; a: string; b: string; l?: string; dash?: boolean }

export interface BoardDocument {
  format: 'king.board';
  version: 1;
  kind: 'canvas' | 'flow';
  camera?: Camera;
  nodes: BoardNode[];
  edges: BoardEdge[];
}

// ---------- native -> web ----------

/** Project search reveal (code surface). `line` 1-based; `column`/`length` in UTF-16 units. When the
 *  text at line/column differs (formatted JSON, edited draft) the `occurrence`-th match of `text` is used. */
export interface RevealRequest {
  line: number; column: number; length: number; text: string; occurrence: number;
  query: string; caseSensitive: boolean; wholeWord: boolean; regex: boolean;
}

export type NativeToWeb =
  | { v: 1; type: 'doc.load'; id: string; kind: DocKind; text: string; readOnly: boolean; language?: string;
      fileName: string; theme: ThemeKey; dark: boolean; zoom: number; rev: string; cards?: Record<string, CardData>
      // --- optional editor fields (additive, editor track; see bridge/PROTOCOL.md) ---
      editing?: boolean;          // initial mode; defaults to !readOnly
      anchor?: string;            // md: scroll anchor previously reported via `scroll`
      readingWidth?: number;      // md: reading column width in px (default 700)
      header?: DocHeader;         // md: meta line + optional cover above the text
      softWrap?: boolean;         // code: soft wrap (default false; true for md/txt)
      formatOnView?: boolean;     // code/json: pretty-print while viewing (display only)
      baseURL?: string;           // code/html: <base href> for the split preview (relative assets)
      autoFocus?: boolean;        // focus the editor on load (false for live-editable files during preview)
      locale?: 'en' | 'zh-Hans';  // UI language; default English
    }
  | { v: 1; type: 'theme.set'; theme: ThemeKey; dark: boolean }
  | { v: 1; type: 'zoom.set'; zoom: number }
  | { v: 1; type: 'mode.set'; editing: boolean }
  | { v: 1; type: 'find.run'; query: string; index: number }          // reply: FindResult
  | { v: 1; type: 'find.clear' }
  | { v: 1; type: 'outline.goto'; index: number }
  | ({ v: 1; type: 'editor.reveal' } & RevealRequest)                // code: project search result; reply: FindResult
  | { v: 1; type: 'board.refUpdated'; key: string; card: CardData }   // key = refKey(ref)
  | { v: 1; type: 'board.refMoved'; from: FileRef; to: FileRef; card: CardData } // file renamed/moved: rewrite refs
  | { v: 1; type: 'board.insertRefs'; cards: CardData[]; at?: { x: number; y: number } | 'center' | 'right' }
  | { v: 1; type: 'board.command'; command: 'fitAll' | 'zoomIn' | 'zoomOut' | 'undo' | 'redo' | 'delete' | 'selectAll' | 'fitFrame' }
  | { v: 1; type: 'board.drop'; cards: CardData[]; clientX: number; clientY: number }
  | { v: 1; type: 'doc.requestText' }                                  // reply: { text }
  // --- board extensions (board track; see PROTOCOL.md "Board") ---
  | { v: 1; type: 'board.select'; ids: string[]; fit?: boolean }       // layers panel: select (+ fit camera)
  | { v: 1; type: 'board.updateNode'; id: string; patch: BoardNodePatch } // inspector property edit (undoable)
  | { v: 1; type: 'board.setTool'; tool: BoardTool }
  | { v: 1; type: 'board.drawer'; open: boolean; scope?: 'library' | 'project'; query?: string }
  /** Trackpad pinch forwarded natively: multiply zoom by `scale` around view point (x, y); no scale = smart zoom. */
  | { v: 1; type: 'board.magnify'; scale?: number | null; x: number; y: number }
  /** App settings › 画板 (sent before `doc.load` and whenever they change). */
  | ({ v: 1; type: 'board.prefs' } & Partial<BoardPrefs>);

export type BoardGrid = 'dots' | 'lines' | 'none';
export type EdgeStyle = 'curve' | 'elbow' | 'straight';
/** Board preferences: canvas grid, edge routing, default direction of new mind maps. */
export interface BoardPrefs { grid: BoardGrid; edge: EdgeStyle; mindDir: MindDir; locale?: 'en' | 'zh-Hans' }

export type BoardTool = 'brush' | 'eraser' | 'select' | 'hand' | 'frame' | 'sticky' | 'text' | 'link' | 'mind' | 'flow' | 'seq' | 'shape' | 'todo';
export type BoardNodePatch = Partial<{
  shape: ShapeKind; title: string; color: Accent | StickyColor | InkColor; brush: InkStyle['brush']; width: number; opacity: number; dir: MindDir; t: string; sub: string; w: number; h: number; collapsed: boolean;
}>;

export interface FindResult { count: number; index: number }

/** Markdown document header (spec/v7/04-documents.md §3). Strings are pre-localized natively. */
export interface DocHeader { meta: string; cover?: string; editingLabel?: string }

/** Reply to `doc.save`. */
export interface SaveResult { ok: boolean; rev?: string; error?: string }

// ---------- web -> native ----------

export interface OutlineItem { level: number; text: string; index: number }
export interface LayerItem { id: string; kind: BoardNode['k']; label: string; depth: number; color?: Accent | InkColor }

export type WebToNative =
  | { v: 1; type: 'ready'; surface: 'md-editor' | 'code-editor' | 'board' | 'diff-view' }
  | { v: 1; type: 'diff.state'; index: number; total: number }
  | { v: 1; type: 'doc.changed'; id: string; text: string; dirty: boolean }
  | { v: 1; type: 'doc.save'; id: string; text: string; rev: string }               // reply: { ok, rev?, error? }
  | { v: 1; type: 'board.changed'; id: string; doc: BoardDocument }                 // debounced full document
  | { v: 1; type: 'nav.open'; ref: FileRef; from?: { camera?: Camera; selection?: string[]; anchor?: string } }
  | { v: 1; type: 'link.open'; href: string }
  | { v: 1; type: 'asset.resolve'; refs: FileRef[] }                                 // reply: Record<refKey, CardData>
  | { v: 1; type: 'files.list'; scope: 'library' | 'project'; query: string }       // reply: FileListItem[]
  | { v: 1; type: 'files.importDropped'; at: { x: number; y: number } }            // native owns Finder drops
  | { v: 1; type: 'files.create'; kind: NewFileKind; name: string }                // reply: CardData (file created next to the board)
  | { v: 1; type: 'ui.state'; canUndo: boolean; canRedo: boolean; selection: string[]; layers?: LayerItem[];
      outline?: OutlineItem[]; selected?: BoardNode | null; stats?: { nodes: number; edges: number; groups: number; refs: number };
      refs?: FileRef[];           // board: referenced files, unique, in board order (inspector「引用的文件」)
      members?: number | null;    // board: member count when exactly one frame is selected
      // editor track additions (optional):
      cursor?: { line: number; col: number; selections: number }; dirty?: boolean;
      jsonError?: { message: string; line: number; col: number } | null }
  | { v: 1; type: 'scroll'; anchor: string; y: number }
  | { v: 1; type: 'log'; level: 'info' | 'warn' | 'error'; message: string }
  // --- board extensions ---
  | { v: 1; type: 'board.refAction'; ref: FileRef; action: 'relocate' | 'restore' } // missing / trashed card actions
  | { v: 1; type: 'board.copyText'; text: string };                                  // clipboard fallback

export const refKey = (r: FileRef): string => (r.scope === 'library' ? `lib:${r.id}` : `prj:${r.project}:${r.path}`);
