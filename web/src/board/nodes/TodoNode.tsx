// To-do list node: title + progress, checkable rows (double click / ↩ to edit, ↩ in a row continues with a
// new row, emptied rows disappear), 「添加事项」 at the bottom.
import { useComputed } from '@preact/signals';
import type { NodeOf } from '../model';
import type { Controller } from '../engine/controller';
import { TODO, todoProgress } from '../diagrams/todo';
import { accentHex } from '../theme';
import { Icon } from '../chrome/Icon';
import { Editable } from './Editable';
import { tr } from '../../shared/i18n';

export function TodoNode({ n, cls, ctl }: { n: NodeOf<'todo'>; cls: string; ctl: Controller }) {
  const s = ctl.store;
  const editing = useComputed(() => { const e = s.editing.value; return e && e.id === n.id ? e : null; }).value;
  const ro = s.readOnly.value;
  const { done, total } = todoProgress(n.items);
  return (
    <div class={`cv-node todo${cls}`} data-nid={n.id} style={{ left: n.x, top: n.y, width: n.w ?? TODO.w, '--c': accentHex(n.color, 'blue') }}>
      <div class="td-h" data-nid={n.id} data-tab="1">
        <Icon n="todo" />
        <Editable editing={editing?.field === 'title'} seed={editing?.field === 'title' ? editing.seed : undefined} value={n.title} multiline={false} cls="ttl"
          onCommit={(v) => { s.editing.value = null; if (v && v !== n.title) ctl.patchNode(n.id, { title: v }); }}
          onCancel={() => { s.editing.value = null; }} />
        <span class="td-n">{done}/{total}</span>
        <i class="td-p" style={{ width: total ? `${(done / total) * 100}%` : 0 }} />
      </div>
      <div class="td-list">
        {n.items.map((it) => (
          <div key={it.id} class={`td-it${it.done ? ' done' : ''}`} data-tid={it.id} data-region={n.id}>
            <button class="td-ck" title={it.done ? tr('Mark incomplete', '标记为未完成') : tr('Mark done', '标记为完成')} onClick={() => ctl.todoToggle(n.id, it.id)}>
              {it.done && <Icon n="check" />}
            </button>
            <Editable editing={editing?.topic === it.id} seed={editing?.topic === it.id ? editing.seed : undefined} value={it.t} multiline={false} cls="td-t"
              onCommit={(v, via) => ctl.todoCommit(n.id, it.id, v, via === 'enter')}
              onCancel={() => { s.editing.value = null; if (!it.t) ctl.todoRemove(n.id, it.id); }} />
            {!ro && <button class="td-x" title={tr('Delete', "删除")} onClick={() => ctl.todoRemove(n.id, it.id)}><Icon n="close" /></button>}
          </div>
        ))}
      </div>
      {!ro && <button class="td-add" onClick={() => ctl.todoAdd(n.id)}><Icon n="plus" />{tr('Add item', '添加事项')}</button>}
    </div>
  );
}
