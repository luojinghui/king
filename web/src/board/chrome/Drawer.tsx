// Import drawer (spec/v7/06-canvas.md §3.1): 文库/项目 tabs, type filter (网页 = live HTML embeds), name filter,
// grouped list from `files.list`.
import { useContext, useEffect, useRef, useState } from 'preact/hooks';
import type { FileListItem, FileType } from '../../bridge/schema';
import type { DrawerFilter } from '../engine/store';
import { BoardContext } from '../engine/controller';
import { tr } from '../../shared/i18n';
import { request } from '../port';
import { accentHex } from '../theme';
import { BADGE, TICON } from '../card/meta';
import { Icon } from './Icon';

export const DRAG_MIME = 'application/x-king-file';

const FILTERS: { k: DrawerFilter; label: string }[] = [
  { k: 'all', label: 'all' }, { k: 'doc', label: 'doc' }, { k: 'web', label: 'web' }, { k: 'image', label: 'image' },
];
const filterOf = (t: FileType): DrawerFilter => (t === 'html' ? 'web' : t === 'png' ? 'image' : 'doc');

export function filterItems(items: FileListItem[], query: string, filter: DrawerFilter = 'all'): Map<string, FileListItem[]> {
  const q = query.trim().toLowerCase();
  const groups = new Map<string, FileListItem[]>();
  for (const it of items) {
    if (it.type === 'canvas' || it.type === 'flow' || it.type === 'folder') continue;
    if (filter !== 'all' && filterOf(it.type) !== filter) continue;
    if (q && !it.name.toLowerCase().includes(q)) continue;
    const g = it.group || tr('Space', '空间');
    (groups.get(g) ?? groups.set(g, []).get(g)!).push(it);
  }
  return groups;
}

/** Folder tree built from `group` paths ("proj / a / b"); single-child folder chains are compacted ("a / b"). */
export interface DirNode { key: string; name: string; dirs: DirNode[]; files: FileListItem[]; count: number }

export function buildTree(groups: Map<string, FileListItem[]>, rootGroup?: string): DirNode {
  type Raw = { key: string; name: string; dirs: Map<string, Raw>; files: FileListItem[] };
  const root: Raw = { key: '', name: '', dirs: new Map(), files: [] };
  for (const [g, fs] of groups) {
    let n = root;
    if (g !== rootGroup) for (const seg of g.split(' / ')) {
      const key = n.key ? `${n.key}/${seg}` : seg;
      n = n.dirs.get(seg) ?? n.dirs.set(seg, { key, name: seg, dirs: new Map(), files: [] }).get(seg)!;
    }
    n.files.push(...fs);
  }
  const fin = (r: Raw, isRoot: boolean): DirNode => {
    let cur = r, name = r.name;
    while (!isRoot && cur.files.length === 0 && cur.dirs.size === 1) {
      cur = cur.dirs.values().next().value!;
      name += ` / ${cur.name}`;
    }
    const dirs = [...cur.dirs.values()].map((d) => fin(d, false));
    return { key: cur.key, name, dirs, files: cur.files, count: cur.files.length + dirs.reduce((a, d) => a + d.count, 0) };
  };
  return fin(root, true);
}

export function Drawer() {
  const ctl = useContext(BoardContext);
  const s = ctl.store;
  const dr = s.drawer.value;
  const [items, setItems] = useState<FileListItem[] | null>(null);
  const inputRef = useRef<HTMLInputElement>(null);
  const [toggled, setToggled] = useState<Set<string>>(() => new Set());
  useEffect(() => {
    if (!dr.open) return;
    let alive = true;
    const t = setTimeout(() => {
      request<FileListItem[]>({ v: 1, type: 'files.list', scope: dr.scope, query: dr.query })
        .then((r) => { if (alive) setItems(Array.isArray(r) ? r : []); })
        .catch(() => { if (alive) setItems([]); });
    }, dr.query ? 150 : 0);
    return () => { alive = false; clearTimeout(t); };
  }, [dr.open, dr.scope, dr.query]);
  if (!dr.open) return null;
  const filter = dr.filter ?? 'all';
  const groups = filterItems(items ?? [], dr.query, filter);
  const tree = buildTree(groups, dr.scope === 'library' ? tr('Space', '空间') : undefined);
  const searching = !!dr.query.trim();
  const isOpen = (key: string, depth: number) => (searching || depth === 0) !== toggled.has(`${dr.scope}:${key}`);
  const toggle = (key: string) => setToggled((t) => { const n = new Set(t); const k = `${dr.scope}:${key}`; n.has(k) ? n.delete(k) : n.add(k); return n; });
  const fileRow = (f: FileListItem, depth: number) => (
    <div key={`f:${f.ref.path}/${f.name}`} class="dr-item" draggable style={{ '--c': accentHex(f.accent), paddingLeft: `${8 + depth * 14}px` }} title={f.group ? `${f.group} / ${f.name}` : f.name}
      onDragStart={(e) => { e.dataTransfer?.setData(DRAG_MIME, JSON.stringify(f)); e.dataTransfer?.setData('text/plain', f.name); if (e.dataTransfer) e.dataTransfer.effectAllowed = 'copy'; }}
      onClick={() => void ctl.insertListItem(f, 'center')}>
      <span class="lico"><Icon n={TICON[f.type] ?? 'doc'} /></span><span class="nm">{f.name}</span><span class="badge">{BADGE[f.type]}</span>
    </div>
  );
  const dirBody = (node: DirNode, depth: number): unknown[] => [
    ...node.dirs.map((d) => {
      const open = isOpen(d.key, depth);
      return [
        <div key={`d:${d.key}`} class={`dr-dir${open ? ' open' : ''}`} style={{ paddingLeft: `${4 + depth * 14}px` }} title={d.key.split('/').join(' / ')} onClick={() => toggle(d.key)}>
          <Icon n={open ? 'chevD' : 'chevR'} cls="chev" /><Icon n="folder" cls="fd" /><span class="nm">{d.name}</span><span class="ct">{d.count}</span>
        </div>,
        ...(open ? dirBody(d, depth + 1) : []),
      ];
    }).flat(),
    ...node.files.map((f) => fileRow(f, depth)),
  ];
  const set = (p: Partial<typeof dr>) => { s.drawer.value = { ...s.drawer.peek(), ...p }; };
  return (
    <div class="cv-drawer" onPointerDown={(e) => e.stopPropagation()} onWheel={(e) => e.stopPropagation()}>
      <div class="dh"><Icon n="import" /><span>{tr('Import', '引入文件')}</span><button class="tb" title={tr('Close', "关闭")} onClick={() => set({ open: false, query: '' })}><Icon n="close" /></button></div>
      <div class="ins-seg">
        <button class={dr.scope === 'library' ? 'on' : ''} onClick={() => set({ scope: 'library', query: '' })}>{tr('Space', '空间')}</button>
        <button class={dr.scope === 'project' ? 'on' : ''} onClick={() => set({ scope: 'project', query: '' })}>{tr('Project', '项目')}</button>
      </div>
      <div class="dr-types">
        {FILTERS.map((f) => <button key={f.k} class={filter === f.k ? 'on' : ''} onClick={() => set({ filter: f.k })}>{tr(({ all: 'All', doc: 'Docs', web: 'Web', image: 'Images' } as const)[f.k], ({ all: '全部', doc: '文档', web: '网页', image: '图片' } as const)[f.k])}</button>)}
      </div>
      <div class="pv-filter"><Icon n="search" /><input ref={inputRef} placeholder={tr('Filter files', "筛选文件")} value={dr.query} onInput={(e) => set({ query: (e.currentTarget as HTMLInputElement).value })} onKeyDown={(e) => e.stopPropagation()} /></div>
      <div class="dr-list">
        {items === null ? null : groups.size === 0 ? <div class="dr-empty">{tr('No files', '没有文件')}</div> : dirBody(tree, 0)}
      </div>
      <div class="dr-tip">{tr('Drag onto the canvas to reference · click to place in view', '拖到画布建立引用 · 单击放到视图中央')}<br />{filter === 'web' || dr.scope === 'library' ? tr('HTML pages embed as live views', '网页（HTML）以可交互的实时页面嵌入') : tr('Project files are referenced and marked with their source', '项目文件以引用方式放入画板，并标记来源')}</div>
    </div>
  );
}
