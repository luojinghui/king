// Board state: one signal per node (so moving a node only re-renders that node and its edges),
// plus transactions recorded into an undo/redo stack (command pattern with before/after snapshots
// of the touched immutable node objects).
import { batch, computed, signal, type Signal } from '@preact/signals';
import type { BoardDocument, BoardEdge, BoardNode, Camera, CardData, FileRef, MindDir, ShapeKind } from '../../bridge/schema';
import { refKey } from '../../bridge/schema';
import type { Tool } from '../model';

export interface HistoryEntry {
  label: string;
  nodes: Map<string, [BoardNode | null, BoardNode | null]>;
  order: [string[], string[]];
  edges: [BoardEdge[], BoardEdge[]];
}

interface OpenTx { label: string; depth: number; before: Map<string, BoardNode | null>; order0: string[]; edges0: BoardEdge[] }

export interface MindSel { region: string; topic: string }
/** In-place edit: node text / title, a sub-item (`topic`: mind topic, seq `p0`/`m1`, todo row) or an edge label
 * (`field: 'label'`, `id` = edge id). `seed` replaces the text with what the user started typing. */
export interface EditTarget { id: string; topic?: string; field?: 't' | 'title' | 'label'; seed?: string }
/** Mind topic being dragged onto a new parent (client coordinates for the ghost). */
export interface TopicDrag { region: string; topic: string; label: string; cx: number; cy: number; target: string | null }
/** Sequence message being drawn from one lifeline to another (region-local coordinates). */
export interface SeqDraft { region: string; from: number; x: number; y: number; to: number | null }
export interface DrawerState { open: boolean; scope: 'library' | 'project'; query: string; filter?: DrawerFilter }
/** Drawer type filter (「网页」 = HTML files, embedded live). */
export type DrawerFilter = 'all' | 'doc' | 'web' | 'image';
/** Selected participant / message of a sequence diagram. */
export interface SeqSel { region: string; kind: 'p' | 'm'; i: number }
export interface FindState { query: string; hits: string[]; index: number; topics: Set<string> }

const HISTORY_MAX = 300;
let uid = 0;
export const newId = (p = 'n') => `${p}${Date.now().toString(36)}${(uid++).toString(36)}`;

export class BoardStore {
  docId = '';
  readonly kind = signal<'canvas' | 'flow'>('canvas');
  readonly order = signal<string[]>([]);
  readonly edges = signal<BoardEdge[]>([]);
  readonly camera = signal<Camera>({ x: 60, y: 80, z: 0.8 });
  readonly viewport = signal({ w: 1200, h: 800 });
  readonly selection = signal<string[]>([]);
  readonly selEdge = signal<string | null>(null);
  readonly mindSel = signal<MindSel | null>(null);
  readonly seqSel = signal<SeqSel | null>(null);
  readonly topicDrag = signal<TopicDrag | null>(null);
  readonly seqDraft = signal<SeqDraft | null>(null);
  readonly tool = signal<Tool>('select');
  readonly linkFrom = signal<string | null>(null);
  /** Shape placed by the 「图形」 tool. */
  readonly shapeKind = signal<ShapeKind>('rect');
  /** Node under the pointer (quick-connect handles). */
  readonly hover = signal<string | null>(null);
  /** Quick-connect drag in progress: source node and current world point / target node. */
  readonly connecting = signal<{ from: string; x: number; y: number; target: string | null } | null>(null);
  readonly editing = signal<EditTarget | null>(null);
  readonly find = signal<FindState>({ query: '', hits: [], index: 0, topics: new Set() });
  readonly drawer = signal<DrawerState>({ open: false, scope: 'library', query: '' });
  readonly readOnly = signal(false);
  readonly dragging = signal(false);
  readonly loaded = signal(false);
  /** Bumped on every content mutation (drives ui.state). */
  readonly rev = signal(0);
  readonly undoStack = signal<HistoryEntry[]>([]);
  readonly redoStack = signal<HistoryEntry[]>([]);
  readonly canUndo = computed(() => this.undoStack.value.length > 0);
  readonly canRedo = computed(() => this.redoStack.value.length > 0);
  /** Called after each committed change (tx end, undo, redo). */
  onChange: (() => void) | null = null;

  private sigs = new Map<string, Signal<BoardNode>>();
  private cardSigs = new Map<string, Signal<CardData | undefined>>();
  private open: OpenTx | null = null;

  // ---------- reads ----------
  node(id: string): Signal<BoardNode> | undefined { return this.sigs.get(id); }
  get(id: string): BoardNode | undefined { return this.sigs.get(id)?.peek(); }
  /** All nodes in z/order (tracked: subscribes to order and every node). */
  all(): BoardNode[] { return this.order.value.map((id) => this.sigs.get(id)?.value).filter((n): n is BoardNode => !!n); }
  peekAll(): BoardNode[] { return this.order.peek().map((id) => this.sigs.get(id)?.peek()).filter((n): n is BoardNode => !!n); }

  card(key: string): Signal<CardData | undefined> {
    let s = this.cardSigs.get(key);
    if (!s) { s = signal<CardData | undefined>(undefined); this.cardSigs.set(key, s); }
    return s;
  }
  setCards(cards: Record<string, CardData> | undefined) {
    if (!cards) return;
    batch(() => { for (const [k, c] of Object.entries(cards)) this.card(k).value = c; });
  }
  cardsSnapshot(): Record<string, CardData> {
    const o: Record<string, CardData> = {};
    for (const [k, s] of this.cardSigs) if (s.peek()) o[k] = s.peek()!;
    return o;
  }

  // ---------- load / save ----------
  load(doc: BoardDocument, id = this.docId) {
    batch(() => {
      this.docId = id;
      // Keyed node views can survive a reload. Keep their signal subscribed to the new data.
      const previous = this.sigs;
      this.sigs = new Map();
      for (const n of doc.nodes) {
        const sig = previous.get(n.id) ?? signal(n);
        sig.value = n;
        this.sigs.set(n.id, sig);
      }
      this.kind.value = doc.kind;
      this.order.value = doc.nodes.map((n) => n.id);
      this.edges.value = doc.edges;
      if (doc.camera) this.camera.value = doc.camera;
      this.selection.value = [];
      this.selEdge.value = null;
      this.mindSel.value = null;
      this.seqSel.value = null;
      this.editing.value = null;
      this.linkFrom.value = null;
      this.tool.value = 'select';
      this.find.value = { query: '', hits: [], index: 0, topics: new Set() };
      this.undoStack.value = [];
      this.redoStack.value = [];
      this.rev.value++;
      this.loaded.value = true;
    });
  }

  toDocument(): BoardDocument {
    return { format: 'king.board', version: 1, kind: this.kind.peek(), camera: roundCam(this.camera.peek()), nodes: this.peekAll(), edges: this.edges.peek() };
  }

  // ---------- transactions ----------
  begin(label: string): boolean {
    if (this.readOnly.peek()) return false;
    if (this.open) { this.open.depth++; return true; }
    this.open = { label, depth: 1, before: new Map(), order0: this.order.peek(), edges0: this.edges.peek() };
    return true;
  }

  end(): HistoryEntry | null {
    const o = this.open;
    if (!o) return null;
    if (--o.depth > 0) return null;
    this.open = null;
    const nodes = new Map<string, [BoardNode | null, BoardNode | null]>();
    for (const [id, before] of o.before) {
      const after = this.sigs.get(id)?.peek() ?? null;
      if (before !== after) nodes.set(id, [before, after]);
    }
    const order1 = this.order.peek(), edges1 = this.edges.peek();
    if (!nodes.size && order1 === o.order0 && edges1 === o.edges0) return null;
    const entry: HistoryEntry = { label: o.label, nodes, order: [o.order0, order1], edges: [o.edges0, edges1] };
    batch(() => {
      this.undoStack.value = [...this.undoStack.peek(), entry].slice(-HISTORY_MAX);
      this.redoStack.value = [];
    });
    this.onChange?.();
    return entry;
  }

  /** Run `fn` as one undoable step. */
  tx<T>(label: string, fn: () => T): T | undefined {
    if (!this.begin(label)) return undefined;
    try { return batch(fn); } finally { this.end(); }
  }

  private touch(id: string) {
    if (this.open && !this.open.before.has(id)) this.open.before.set(id, this.sigs.get(id)?.peek() ?? null);
  }
  private guard(label: string, fn: () => void) {
    if (this.open) { batch(fn); this.rev.value++; return; }
    this.tx(label, () => { fn(); this.rev.value++; });
  }

  // ---------- mutations ----------
  setNode(n: BoardNode) {
    this.guard('edit', () => {
      this.touch(n.id);
      const s = this.sigs.get(n.id);
      if (s) s.value = n;
    });
  }

  update<N extends BoardNode>(id: string, fn: (n: N) => N) {
    const cur = this.get(id) as N | undefined;
    if (!cur) return;
    const next = fn(cur);
    if (next !== cur) this.setNode(next);
  }

  add(n: BoardNode, index?: number) {
    this.guard('add', () => {
      this.touch(n.id);
      this.sigs.set(n.id, signal(n));
      const o = this.order.peek().filter((x) => x !== n.id);
      if (index === undefined || index > o.length) o.push(n.id); else o.splice(index, 0, n.id);
      this.order.value = o;
    });
  }

  /** Remove nodes and every edge connected to them. Removing a card removes only the reference. */
  remove(ids: string[]) {
    const set = new Set(ids.filter((id) => this.sigs.has(id)));
    if (!set.size) return;
    this.guard('delete', () => {
      for (const id of set) { this.touch(id); this.sigs.delete(id); }
      this.order.value = this.order.peek().filter((id) => !set.has(id));
      const e = this.edges.peek();
      const ne = e.filter((x) => !set.has(x.a) && !set.has(x.b));
      if (ne.length !== e.length) this.edges.value = ne;
      this.selection.value = this.selection.peek().filter((id) => !set.has(id));
      const ms = this.mindSel.peek();
      if (ms && set.has(ms.region)) this.mindSel.value = null;
      const qs = this.seqSel.peek();
      if (qs && set.has(qs.region)) this.seqSel.value = null;
    });
  }

  addEdge(e: BoardEdge) { this.guard('link', () => { this.edges.value = [...this.edges.peek(), e]; }); }
  removeEdge(id: string) { this.guard('delete edge', () => { this.edges.value = this.edges.peek().filter((e) => e.id !== id); if (this.selEdge.peek() === id) this.selEdge.value = null; }); }
  /** Replace an edge with `fn(edge)` (fields can be removed, unlike `updateEdge`). */
  guardEdge(id: string, fn: (e: BoardEdge) => BoardEdge) {
    const cur = this.edges.peek().find((e) => e.id === id);
    if (!cur) return;
    const next = fn(cur);
    if (JSON.stringify(next) === JSON.stringify(cur)) return;
    this.guard('edit edge', () => { this.edges.value = this.edges.peek().map((e) => (e.id === id ? next : e)); });
  }
  updateEdge(id: string, patch: Partial<BoardEdge>) { this.guard('edit edge', () => { this.edges.value = this.edges.peek().map((e) => (e.id === id ? { ...e, ...patch } : e)); }); }

  /** Move nodes by delta from their original positions (used during drag; caller wraps in begin/end). */
  moveTo(origin: Map<string, { x: number; y: number }>, dx: number, dy: number) {
    batch(() => {
      for (const [id, p] of origin) {
        const n = this.get(id);
        if (!n) continue;
        const x = n.k === 'ink' ? p.x + dx : Math.round(p.x + dx);
        const y = n.k === 'ink' ? p.y + dy : Math.round(p.y + dy);
        if (n.x !== x || n.y !== y) this.setNode({ ...n, x, y } as BoardNode);
      }
    });
  }

  /**
   * Points every reference to `from` at `to` (the file was renamed or moved). Not an undoable step —
   * it follows the file system — so history snapshots are rewritten too and undo never restores a stale path.
   */
  rewriteRef(from: FileRef, to: FileRef) {
    const fk = refKey(from), same = (r: FileRef) => refKey(r) === fk && JSON.stringify(r) !== JSON.stringify(to);
    const fix = <N extends BoardNode | null>(n: N): N => ((n?.k === 'card' || n?.k === 'html') && same(n.ref) ? { ...n, ref: to } : n);
    let changed = false;
    batch(() => {
      for (const sig of this.sigs.values()) {
        const n = sig.peek(), m = fix(n);
        if (m !== n) { sig.value = m; changed = true; }
      }
      for (const st of [this.undoStack, this.redoStack]) {
        for (const e of st.peek()) for (const [id, [a, b]] of e.nodes) e.nodes.set(id, [fix(a), fix(b)]);
      }
      if (changed) this.rev.value++;
    });
    if (changed) this.onChange?.();
  }

  setMindDir(id: string, dir: MindDir) { this.update(id, (n) => (n.k === 'mind' && n.dir !== dir ? { ...n, dir } : n)); }

  // ---------- history ----------
  undo() { this.step(true); }
  redo() { this.step(false); }
  private step(undo: boolean) {
    if (this.open || this.readOnly.peek()) return;
    const from = undo ? this.undoStack : this.redoStack, to = undo ? this.redoStack : this.undoStack;
    const st = from.peek();
    const e = st[st.length - 1];
    if (!e) return;
    const k = undo ? 0 : 1;
    batch(() => {
      for (const [id, pair] of e.nodes) {
        const v = pair[k];
        if (!v) { this.sigs.delete(id); continue; }
        const s = this.sigs.get(id);
        if (s) s.value = v; else this.sigs.set(id, signal(v));
      }
      this.order.value = e.order[k];
      this.edges.value = e.edges[k];
      from.value = st.slice(0, -1);
      to.value = [...to.peek(), e];
      const alive = (id: string) => this.sigs.has(id);
      this.selection.value = this.selection.peek().filter(alive);
      const ms = this.mindSel.peek();
      if (ms && !alive(ms.region)) this.mindSel.value = null;
      this.seqSel.value = null;
      this.editing.value = null;
      this.rev.value++;
    });
    this.onChange?.();
  }
}

const r2 = (v: number) => Math.round(v * 100) / 100;
const roundCam = (c: Camera): Camera => ({ x: r2(c.x), y: r2(c.y), z: Math.round(c.z * 1000) / 1000 });
