import { describe, it, expect } from 'vitest';
import { buildModel, wordRanges, foldRanges, chunkAt } from '../src/diff-view/model';

describe('diff model', () => {
  it('numbers old/new lines and groups chunks', () => {
    const m = buildModel(' -++ - ');
    expect(m.oldNo).toEqual([1, 2, 0, 0, 3, 4, 5]);
    expect(m.newNo).toEqual([1, 0, 2, 3, 4, 0, 5]);
    expect(m.chunks).toEqual([{ from: 2, to: 4 }, { from: 6, to: 6 }]);
    expect(chunkAt(m.chunks, 5)).toBe(1);
    expect(chunkAt(m.chunks, 7)).toBe(-1);
  });

  it('marks changed words only for paired, similar lines', () => {
    const lines = ['a', 'const x = shadow(1);', 'const x = shadow(2);', 'zzz', 'totally different'];
    const m = buildModel(' -+-+');
    const w = wordRanges(lines, m);
    expect(w).toEqual([{ line: 2, from: 17, to: 18 }, { line: 3, from: 17, to: 18 }]);
    // Unequal counts: no pairing.
    expect(wordRanges(['x', 'y', 'z'], buildModel('--+'))).toEqual([]);
  });

  it('folds long unchanged runs, keeping 3 lines of context', () => {
    const kinds = ' '.repeat(10) + '+' + ' '.repeat(10);
    expect(foldRanges(buildModel(kinds))).toEqual([{ from: 1, to: 7 }, { from: 15, to: 21 }]);
    // Short runs (< 4 lines) stay visible.
    expect(foldRanges(buildModel('     +     '))).toEqual([]);
    expect(foldRanges(buildModel('   '))).toEqual([]);
  });
});
