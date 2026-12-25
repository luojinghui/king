import { useSignal } from '@preact/signals';
import { useContext } from 'preact/hooks';
import type { InkStyle } from '../../bridge/schema';
import { BoardContext } from '../engine/controller';
import { INKS, inkColors, PENS } from '../engine/ink';
import { isKnown } from '../model';
import { Icon } from './Icon';
import { tr } from '../../shared/i18n';

/** The same controls edit either the active preset or a single selected stroke, never both. */
export function InkPalette() {
  const ctl = useContext(BoardContext), s = ctl.store;
  const sel = s.selection.value;
  const n = sel.length === 1 ? s.node(sel[0])?.value : undefined;
  const stroke = n?.k === 'ink' && isKnown(n) && s.tool.value === 'select' ? n : null;
  const preview = useSignal<{ id: string; opacity: number } | null>(null);
  if (s.readOnly.value || s.kind.value !== 'canvas' || ctl.paletteClosed.value || s.drawer.value.open ||
      (!stroke && s.tool.value !== 'brush')) return null;
  const style = stroke ?? ctl.ink.value[ctl.brush.value];
  const { brush, width, color } = style;
  const key = stroke?.id ?? brush;
  const opacity = preview.value?.id === key ? preview.value.opacity : style.opacity;
  const percent = Math.round(opacity * 100);

  function patch(changes: Partial<InkStyle>) {
    if (stroke) ctl.patchNode(stroke.id, changes);
    else ctl.ink.value = { ...ctl.ink.peek(), [brush]: { ...style, ...changes } };
  }
  function choose(next: InkStyle['brush']) {
    if (next === brush) return;
    if (!stroke) { ctl.brush.value = next; return; }
    const preset = ctl.ink.peek()[next];
    patch({ brush: next, width: preset.width, opacity: preset.opacity });
  }
  return (
    <aside class="ink-panel" aria-label={stroke ? tr('Stroke', '笔迹属性') : tr('Brush Settings', '画笔设置')}>
      <div class="ink-head">
        <strong>{stroke ? tr('Stroke', '笔迹属性') : tr('Brush', '画笔')}</strong>
        {stroke && <button class="tb ink-delete" title={tr('Delete stroke', "删除笔迹")} aria-label={tr('Delete stroke', "删除笔迹")} onClick={() => ctl.deleteSelection()}><Icon n="trash" /></button>}
        <button class="tb" title={tr('Hide panel', "收起面板")} aria-label={tr('Hide panel', "收起面板")} onClick={() => { ctl.paletteClosed.value = true; }}><Icon n="close" /></button>
      </div>
      <div class="ink-types">
        {(['pen', 'marker'] as const).map((b) =>
          <button key={b} aria-pressed={brush === b} onClick={() => choose(b)}>
            <Icon n={b === 'pen' ? 'nib' : 'highlight'} />{PENS[b].label}
          </button>)}
      </div>
      <svg class="ink-sample" viewBox="0 0 180 64" aria-hidden="true">
        <path d="M23 41 C46 5 64 11 55 32 S62 55 86 32 S119 10 111 31 S116 55 156 24"
          stroke={INKS[color][1]} opacity={opacity} stroke-width={width} stroke-linecap="round" fill="none" />
      </svg>
      <div class="ink-label">{tr('Color', '颜色')}<span>{INKS[color][0]}</span></div>
      <div class="ink-colors">
        {inkColors.map((c) => (
          <button key={c} style={{ '--ink': INKS[c][1] }} aria-pressed={color === c} aria-label={INKS[c][0]}
            title={INKS[c][0]} onClick={() => patch({ color: c })}>
            {color === c && <Icon n="check" />}
          </button>
        ))}
      </div>
      <div class="ink-label">{tr('Width', '粗细')}<span>{width} pt</span></div>
      <div class="ink-widths">
        {PENS[brush].widths.map((w) =>
          <button key={w} title={w + ' pt'} aria-label={w + ' pt'} aria-pressed={width === w} onClick={() => patch({ width: w })}>
            <i style={{ height: brush === 'marker' ? w / 2 : w }} />
          </button>)}
      </div>
      <div class="ink-label">{tr('Opacity', '透明度')}<span>{percent}%</span></div>
      <input type="range" aria-label={tr('Opacity', "透明度")} min={10} max={100} step={5} value={percent}
        style={{ '--percent': (percent - 10) / .9 + '%' }}
        onInput={(e) => { preview.value = { id: key, opacity: +e.currentTarget.value / 100 }; }}
        onChange={(e) => { patch({ opacity: +e.currentTarget.value / 100 }); preview.value = null; }} />
    </aside>
  );
}
