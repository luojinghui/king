// Inspector data (spec/v7/06-canvas.md §4): layers grouped by frame, stats.
import type { BoardEdge, BoardNode, CardData, FileRef, LayerItem } from '../../bridge/schema';
import { refKey } from '../../bridge/schema';
import { isGroup, isKnown, isRef } from '../model';
import { PENS } from './ink';
import { membersOf } from './geometry';
import { plainText } from '../nodes/richMarkdown';
import { tr } from '../../shared/i18n';

export const SHAPE_LABEL = { rect: tr('Rectangle', '矩形'), round: tr('Rounded', '圆角矩形'), ellipse: tr('Ellipse', '椭圆'), diamond: tr('Diamond', '菱形') } as const;

export function nodeLabel(n: BoardNode, cards: (key: string) => CardData | undefined): string {
  switch (n.k) {
    case 'ink': return PENS[n.brush].label;
    case 'card': case 'html': return cards(refKey(n.ref))?.name ?? n.ref.path.split('/').pop() ?? '';
    case 'frame': case 'mind': case 'flow': case 'seq': case 'todo': return n.title;
    case 'text': return plainText(n.t).replace(/\s+/g, ' ');
    case 'idea': case 'sticky': return n.t.replace(/\s+/g, ' ');
    case 'shape': return n.t.replace(/\s+/g, ' ') || SHAPE_LABEL[n.shape];
  }
  return (n as { k: string }).k;
}

export function layers(nodes: readonly BoardNode[], cards: (key: string) => CardData | undefined): LayerItem[] {
  const known = nodes.filter(isKnown);
  const frames = known.filter((n) => n.k === 'frame');
  const inFrame = new Set<string>();
  const out: LayerItem[] = [];
  const serial = new Map(known.filter((n) => n.k === 'ink').map((n, i) => [n.id, i + 1]));
  const item = (n: BoardNode, depth: number): LayerItem => {
    const it: LayerItem = { id: n.id, kind: n.k, label: nodeLabel(n, cards).slice(0, 22), depth };
    if (n.k === 'ink') it.label += ' ' + serial.get(n.id);
    const color = 'color' in n ? n.color : undefined;
    if (color && n.k !== 'sticky') it.color = color as LayerItem['color'];
    return it;
  };
  for (const f of frames) {
    out.push(item(f, 0));
    for (const m of membersOf(known, f)) { if (!inFrame.has(m.id)) { inFrame.add(m.id); } out.push(item(m, 1)); }
  }
  for (const n of known) if (n.k !== 'frame' && !inFrame.has(n.id)) out.push(item(n, 0));
  return out;
}

export function stats(nodes: readonly BoardNode[], edges: readonly BoardEdge[]) {
  const known = nodes.filter(isKnown);
  return {
    nodes: known.length,
    edges: edges.length,
    groups: known.filter(isGroup).length,
    refs: new Set(known.filter(isRef).map((n) => refKey(n.ref))).size,
  };
}

/** Referenced files, unique by `refKey`, in board order. */
export function refsOf(nodes: readonly BoardNode[]): FileRef[] {
  const seen = new Set<string>(), out: FileRef[] = [];
  for (const n of nodes) {
    if (!isKnown(n) || !isRef(n)) continue;
    const k = refKey(n.ref);
    if (!seen.has(k)) { seen.add(k); out.push(n.ref); }
  }
  return out;
}
