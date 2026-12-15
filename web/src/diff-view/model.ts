// Pure whole-file diff model (spec/v7/12-git.md §3). Lines are 1-based like CodeMirror's.

export type Kind = ' ' | '+' | '-';

/** A run of changed lines [from, to] (inclusive). */
export interface Chunk { from: number; to: number }

/** Changed character range inside one line, as offsets from the line start. */
export interface WordRange { line: number; from: number; to: number }

export interface DiffModel {
  kinds: Kind[];
  /** Old (HEAD) line number per line, 0 for added lines. */
  oldNo: number[];
  /** New (working tree) line number per line, 0 for deleted lines. */
  newNo: number[];
  chunks: Chunk[];
}

export function buildModel(kinds: string): DiffModel {
  const k = Array.from(kinds) as Kind[];
  const oldNo: number[] = [], newNo: number[] = [], chunks: Chunk[] = [];
  let o = 0, n = 0;
  k.forEach((c, i) => {
    if (c !== '+') o++;
    if (c !== '-') n++;
    oldNo.push(c === '+' ? 0 : o);
    newNo.push(c === '-' ? 0 : n);
    const line = i + 1;
    if (c === ' ') return;
    const last = chunks[chunks.length - 1];
    if (last && last.to === line - 1) last.to = line; else chunks.push({ from: line, to: line });
  });
  return { kinds: k, oldNo, newNo, chunks };
}

/**
 * Changed parts of paired lines: inside each chunk the i-th deleted line pairs with the i-th added line
 * when both sides have the same count. Only pairs that share a meaningful common prefix/suffix are marked
 * (otherwise the whole line changed and the line background says enough).
 */
export function wordRanges(lines: string[], model: DiffModel): WordRange[] {
  const out: WordRange[] = [];
  for (const ch of model.chunks) {
    const dels: number[] = [], adds: number[] = [];
    for (let l = ch.from; l <= ch.to; l++) (model.kinds[l - 1] === '-' ? dels : adds).push(l);
    if (!dels.length || dels.length !== adds.length) continue;
    dels.forEach((d, i) => {
      const a = lines[d - 1] ?? '', b = lines[adds[i] - 1] ?? '';
      let p = 0;
      while (p < a.length && p < b.length && a[p] === b[p]) p++;
      let s = 0;
      while (s < a.length - p && s < b.length - p && a[a.length - 1 - s] === b[b.length - 1 - s]) s++;
      const common = p + s;
      if (common < 3 || common < Math.min(a.length, b.length) * 0.3) return;
      if (a.length - s > p) out.push({ line: d, from: p, to: a.length - s });
      if (b.length - s > p) out.push({ line: adds[i], from: p, to: b.length - s });
    });
  }
  return out;
}

/** Unchanged regions to collapse in 仅看变更: keeps `margin` lines around each change, folds runs ≥ minSize. */
export function foldRanges(model: DiffModel, margin = 3, minSize = 4): Chunk[] {
  const total = model.kinds.length;
  const keep = new Array<boolean>(total + 2).fill(false);
  for (const ch of model.chunks) {
    for (let l = Math.max(1, ch.from - margin); l <= Math.min(total, ch.to + margin); l++) keep[l] = true;
  }
  const out: Chunk[] = [];
  let start = 0;
  for (let l = 1; l <= total + 1; l++) {
    const folded = l <= total && !keep[l];
    if (folded && !start) start = l;
    if (!folded && start) {
      if (l - start >= minSize) out.push({ from: start, to: l - 1 });
      start = 0;
    }
  }
  return out;
}

/** Index of the chunk at or after `line` (for "which change am I on"), -1 when none. */
export function chunkAt(chunks: Chunk[], line: number): number {
  for (let i = 0; i < chunks.length; i++) if (chunks[i].to >= line) return i;
  return -1;
}
