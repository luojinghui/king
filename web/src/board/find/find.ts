// Board find (spec/v7/05-find-open.md, 06 §5): match node texts, card names, mind topics, flow/seq labels.
import type { BoardNode, CardData, MindTopic } from '../../bridge/schema';
import { refKey } from '../../bridge/schema';
import { plainText } from '../nodes/richMarkdown';

export interface FindMatch { hits: string[]; topics: Set<string> }

/** Searchable text of a node (excluding mind topics, which are matched individually). */
export function nodeText(n: BoardNode, cards: (key: string) => CardData | undefined): string {
  const parts: (string | undefined)[] = [];
  switch (n.k) {
    case 'frame': parts.push(n.title); break;
    case 'idea': parts.push(n.t, n.sub); break;
    case 'text': parts.push(plainText(n.t), n.sub); break;
    case 'sticky': case 'shape': parts.push(n.t); break;
    case 'card': case 'html': {
      const c = cards(refKey(n.ref));
      parts.push(c?.name, c?.title, n.ref.path.split('/').pop());
      break;
    }
    case 'mind': parts.push(n.title); break;
    case 'flow': parts.push(n.title, ...n.flow.nodes.map((x) => x.t), ...n.flow.edges.map((e) => e[4])); break;
    case 'seq': parts.push(n.title, ...n.seq.parts, ...n.seq.msgs.map((m) => m[2])); break;
    case 'todo': parts.push(n.title, ...n.items.map((i) => i.t)); break;
  }
  return parts.filter(Boolean).join(' ');
}

export function matchBoard(nodes: readonly BoardNode[], query: string, cards: (key: string) => CardData | undefined): FindMatch {
  const q = query.trim().toLowerCase();
  const hits: string[] = [];
  const topics = new Set<string>();
  if (!q) return { hits, topics };
  for (const n of nodes) {
    let hit = nodeText(n, cards).toLowerCase().includes(q);
    if (n.k === 'mind') {
      const walk = (t: MindTopic) => { if (t.t.toLowerCase().includes(q)) { topics.add(t.id); hit = true; } (t.c || []).forEach(walk); };
      walk(n.tree);
    }
    if (hit) hits.push(n.id);
  }
  return { hits, topics };
}

/** Normalize a requested index into [0, count). */
export const wrapIndex = (i: number, count: number) => (count ? ((i % count) + count) % count : 0);
