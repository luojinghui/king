import type { MindDir } from '../../bridge/schema';
import type { Controller, MenuSpec } from '../engine/controller';
import { toMarkdown } from '../diagrams/mind';
import { post } from '../port';
import { tr } from '../../shared/i18n';

const anchor = (ctl: Controller, el: HTMLElement) => {
  const r = el.getBoundingClientRect(), c = ctl.canvasEl?.getBoundingClientRect() ?? { left: 0, top: 0 };
  return { x: r.left - c.left, y: r.bottom - c.top + 6 };
};

export async function copyText(text: string) {
  try { await navigator.clipboard.writeText(text); } catch { post({ v: 1, type: 'board.copyText', text }); }
}

/** Mind map "形态" menu on the region tab (spec/v7/07-diagram.md §3.1). */
export function mindMenu(ctl: Controller, id: string, el: HTMLElement): MenuSpec {
  const n = ctl.store.get(id);
  const dir = n?.k === 'mind' ? n.dir : 'right';
  const set = (d: MindDir) => () => ctl.store.setMindDir(id, d);
  return {
    ...anchor(ctl, el),
    items: [
      { header: tr('Show as', '显示为') },
      { label: tr('Mind Map · Right', '思维导图 · 向右展开'), check: dir === 'right', run: set('right') },
      { label: tr('Org Chart · Down', '组织结构 · 向下展开'), check: dir === 'down', run: set('down') },
      { label: tr('Outline', '大纲列表'), check: dir === 'outline', run: set('outline') },
      'sep',
      { label: tr('Convert to Flowchart', '转为流程图（可编辑图形）'), icon: 'flow', run: () => ctl.mindToFlowchart(id) },
      {
        label: tr('Export Markdown Outline', '导出为 Markdown 大纲'), icon: 'doc', run: () => {
          const m = ctl.store.get(id);
          if (m?.k === 'mind') void copyText(toMarkdown(m.tree));
        },
      },
    ],
  };
}
