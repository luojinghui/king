// In-place text editing: ↩ commits, ⇧↩ inserts a newline, esc cancels, blur commits.
import { useLayoutEffect, useRef } from 'preact/hooks';

interface Props {
  editing: boolean;
  value: string;
  /** `via`: how editing ended (↩, ⇥ when `tabbable`, or focus loss). */
  onCommit: (v: string, via: 'enter' | 'blur' | 'tab') => void;
  onCancel: () => void;
  tag?: 'span' | 'div';
  cls?: string;
  multiline?: boolean;
  editKey?: string;
  /** Typed key that started editing: replaces the text, caret at the end. */
  seed?: string;
  /** ⇥ commits with via 'tab' (mind map: add child; shapes: continue the chart). */
  tabbable?: boolean;
}

export function Editable({ editing, value, onCommit, onCancel, tag = 'span', cls = '', multiline = true, editKey, seed, tabbable }: Props) {
  const ref = useRef<HTMLElement>(null);
  const done = useRef(false);
  useLayoutEffect(() => {
    if (!editing || !ref.current) return;
    const el = ref.current;
    done.current = false;
    el.textContent = seed ?? value;
    el.focus();
    const r = document.createRange();
    r.selectNodeContents(el);
    if (seed !== undefined) r.collapse(false);
    const s = getSelection();
    s?.removeAllRanges();
    s?.addRange(r);
  }, [editing]);
  const Tag = tag;
  if (!editing) return <Tag key="v" class={cls} data-edit={editKey}>{value}</Tag>;
  const finish = (commit: boolean, via: 'enter' | 'blur' | 'tab' = 'blur') => {
    if (done.current) return;
    done.current = true;
    const v = (ref.current?.innerText ?? '').replace(/\n$/, '');
    commit ? onCommit(multiline ? v.trim() : v.replace(/\n/g, ' ').trim(), via) : onCancel();
  };
  return (
    <Tag
      key="e"
      ref={ref as never}
      class={`${cls} editing`}
      contentEditable={'plaintext-only' as unknown as boolean}
      onKeyDown={(e) => {
        e.stopPropagation();
        if (e.key === 'Enter' && !e.shiftKey && !e.isComposing) { e.preventDefault(); finish(true, 'enter'); }
        else if (e.key === 'Enter' && e.shiftKey && !multiline) e.preventDefault();
        else if (e.key === 'Escape') { e.preventDefault(); finish(false); }
        else if (e.key === 'Tab' && tabbable && !e.isComposing) { e.preventDefault(); finish(true, 'tab'); }
      }}
      onBlur={() => finish(true)}
      onPointerDown={(e) => e.stopPropagation()}
      onDblClick={(e) => e.stopPropagation()}
    />
  );
}
