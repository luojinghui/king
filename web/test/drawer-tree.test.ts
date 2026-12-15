import { describe, expect, it } from 'vitest';
import { buildTree, filterItems } from '../src/board/chrome/Drawer';
import type { FileListItem } from '../src/bridge/schema';

const f = (name: string, group: string): FileListItem =>
  ({ ref: { kind: 'project', project: 'p', path: `${group}/${name}` }, name, type: 'md', accent: 'blue', group } as unknown as FileListItem);

describe('drawer tree', () => {
  it('nests groups, compacts single-child chains and counts files', () => {
    const items = [
      f('a.md', 'proj / spec / 2026 / sop'), f('b.md', 'proj / spec / 2026 / sop'),
      f('c.md', 'proj / spec / 2026 / sop / reference'), f('d.md', 'proj / spec / 2026 / audit'), f('r.md', 'proj'),
    ];
    const root = buildTree(filterItems(items, ''));
    expect(root.dirs.map((d) => d.name)).toEqual(['proj']);
    const proj = root.dirs[0];
    expect(proj.count).toBe(5);
    expect(proj.files.map((x) => x.name)).toEqual(['r.md']);
    expect(proj.dirs.map((d) => d.name)).toEqual(['spec / 2026']);
    const year = proj.dirs[0];
    expect(year.dirs.map((d) => [d.name, d.count])).toEqual([['sop', 3], ['audit', 1]]);
  });
  it('treats the library root group as top-level files', () => {
    const root = buildTree(filterItems([f('x.md', '文库'), f('y.md', 'notes')], ''), '文库');
    expect(root.files.map((x) => x.name)).toEqual(['x.md']);
    expect(root.dirs.map((d) => d.name)).toEqual(['notes']);
  });
});
