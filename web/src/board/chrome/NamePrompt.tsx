// Name field for files created from the board (「新建 Markdown / JSON / 白板」). ↩ creates, esc cancels.
import { useContext, useLayoutEffect, useRef } from 'preact/hooks';
import { BoardContext } from '../engine/controller';
import { Icon } from './Icon';
import { tr } from '../../shared/i18n';

const META = {
  md: { ext: '.md', base: tr('Untitled', '未命名文档'), label: tr('MD Document', 'Markdown 文档'), icon: 'doc' },
  json: { ext: '.json', base: tr('Untitled Data', '未命名数据'), label: 'JSON', icon: 'braces' },
  canvas: { ext: '.kcanvas', base: tr('Untitled Board', '未命名白板'), label: tr('Board', '白板'), icon: 'canvas' },
} as const;

export function NamePrompt() {
  const ctl = useContext(BoardContext);
  const p = ctl.prompt.value;
  const input = useRef<HTMLInputElement>(null);
  useLayoutEffect(() => { if (p) { input.current?.focus(); input.current?.select(); } }, [p]);
  if (!p) return null;
  const m = META[p.kind];
  const done = (create: boolean) => {
    const raw = (input.current?.value ?? '').trim();
    ctl.prompt.value = null;
    if (!create) return;
    const base = (raw || m.base).replace(/[/:]/g, '-');
    const name = base.toLowerCase().endsWith(m.ext) ? base : base + m.ext;
    void ctl.createFile(p.kind, name, p.at);
  };
  const vw = ctl.store.viewport.peek().w;
  return (
    <div class="cv-prompt" style={{ left: Math.max(12, Math.min(p.sx - 150, vw - 312)), top: Math.max(56, p.sy - 24) }}
      onPointerDown={(e) => e.stopPropagation()}>
      <div class="pp-h"><Icon n={m.icon} />{tr('New ', '新建')}{m.label}</div>
      <div class="pp-row">
        <input ref={input} defaultValue={m.base} spellcheck={false}
          onKeyDown={(e) => {
            e.stopPropagation();
            if (e.key === 'Enter' && !e.isComposing) { e.preventDefault(); done(true); }
            else if (e.key === 'Escape') { e.preventDefault(); done(false); }
          }} />
        <span class="pp-ext">{m.ext}</span>
      </div>
      <div class="pp-f">
        <span>{tr('Saved next to the board · ↩ to create', '保存到画板所在目录 · ↩ 创建')}</span>
        <button class="pp-b" onClick={() => done(false)}>{tr('Cancel', '取消')}</button>
        <button class="pp-b pri" onClick={() => done(true)}>{tr('Create', '创建')}</button>
      </div>
    </div>
  );
}
