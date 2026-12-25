// Shared file card (spec/v7/02-library.md §3) rendering native-produced CardData. Must match gallery cards.
import type { CardData, FileRef, FileType } from '../../bridge/schema';
import { accentHex } from '../theme';
import { Icon } from '../chrome/Icon';
import { BADGE, TICON } from './meta';
import { highlight } from './highlight';
import { boardThumbSVG } from './thumbs';
import { tr } from '../../shared/i18n';

const bg = (url?: string) => (url ? { backgroundImage: `url(${JSON.stringify(url)})` } : undefined);

function Thumb({ c }: { c: CardData }) {
  switch (c.type) {
    case 'md':
      return (
        <div class="th-md">
          {c.coverURL && <div class="cover art" style={bg(c.coverURL)} />}
          <div class="paper">
            {c.emoji && !c.coverURL ? <div class="emo">{c.emoji}</div> : <div class="rule" />}
            <div class="h">{c.title}</div>
            <div class="ex">{c.excerpt ?? ''}</div>
          </div>
        </div>
      );
    case 'png':
      return <div class="th-img art" style={bg(c.thumbURL)} />;
    case 'json': case 'js': case 'css':
      return <div class="th-code"><pre dangerouslySetInnerHTML={{ __html: highlight(c.type, c.codeSnippet ?? '') }} /></div>;
    case 'txt':
      return <div class="th-code" style={{ background: 'var(--paper)' }}><pre>{c.codeSnippet ?? c.excerpt ?? ''}</pre></div>;
    case 'html':
      return (
        <div class="th-html">
          <div class="bar"><i /><i /><i /><span /></div>
          {c.thumbURL ? <div class="shot" style={bg(c.thumbURL)} /> : <>
            <div class="hero art"><b /><s /></div>
            <div class="row"><div /><div /><div /></div>
          </>}
        </div>
      );
    case 'pdf':
      return (
        <div class="th-pdf">
          <div class="pg b" />
          {c.thumbURL ? <div class="pg" style={bg(c.thumbURL)} /> : (
            <div class="pg">
              <div class="pt" /><div class="pl" /><div class="pl" /><div class="pl" /><div class="pl" style={{ width: '60%' }} />
              <div class="pl" style={{ marginTop: '14px' }} /><div class="pl" /><div class="pl" /><div class="pl" />
            </div>
          )}
          <div class="pf">PDF</div>
        </div>
      );
    case 'canvas': case 'flow':
      return <>
        {c.thumbURL ? <div class="th-svg" style={bg(c.thumbURL)} /> : <div class="th-svg" dangerouslySetInnerHTML={{ __html: boardThumbSVG(c.type) }} />}
        <div class="kind-tag"><Icon n={c.type === 'canvas' ? 'canvas' : 'flow'} />{c.type === 'canvas' ? tr('Canvas', '无限画板') : tr('Diagram', '图解画板')}</div>
      </>;
    default:
      return <div class="th-other"><Icon n={TICON[c.type] ?? 'doc'} />{c.name.includes('.') ? c.name.split('.').pop() : ''}</div>;
  }
}

function Folder({ c }: { c: CardData }) {
  const papers = (c.childThumbs ?? []).slice(0, 3);
  const n = Math.min(3, c.childCount ?? papers.length);
  const blanks = Math.max(0, n - papers.length);
  return (
    <div class="fv">
      <div class="back" />
      <div class="papers">
        {papers.map((u, i) => <div key={i} class="pp" style={bg(u)} />)}
        {Array.from({ length: blanks }, (_, i) => <div key={`b${i}`} class="pp"><div class="ln t" /><div class="ln" /><div class="ln" /></div>)}
      </div>
        <div class="front"><div class="big">{c.childCount ?? 0}<small>{tr('items', '项')}</small></div>{c.emoji && <div class="emo">{c.emoji}</div>}</div>
    </div>
  );
}

export interface CardActions { onRelocate?: () => void; onRemove?: () => void; onRestore?: () => void }

/** Card for `c`; while data is pending, a typed placeholder built from the ref. */
export function Card({ c, fallback, actions }: { c?: CardData; fallback?: { ref: FileRef; type?: FileType }; actions?: CardActions }) {
  const data: CardData = c ?? {
    ref: fallback!.ref, name: fallback!.ref.path.split('/').pop() || '', title: (fallback!.ref.path.split('/').pop() || '').replace(/\.md$/, ''),
    type: fallback?.type ?? guessType(fallback!.ref.path), accent: 'slate', pinned: false, modified: '', relTime: '',
  };
  const isF = data.type === 'folder';
  const name = isF || data.type !== 'md' ? data.name : data.title;
  const cls = `card t-${data.type}${data.missing ? ' missing' : ''}${c ? '' : ' pending'}`;
  return (
    <div class={cls} style={{ '--c': accentHex(data.accent) }}>
      {data.pinned && !isF && !data.missing && <div class="pinmark"><Icon n="pin" /></div>}
      {isF ? <Folder c={data} /> : <div class="thumb">{c ? <Thumb c={data} /> : null}</div>}
      {data.missing && (
        <div class="miss">
          <b>{data.missing === 'trashed' ? tr('In Trash', '已在回收站') : tr('Missing', '缺失')}</b>
          <div class="acts">
            {data.missing === 'trashed'
              ? <button data-act="restore" onClick={actions?.onRestore}>{tr('Restore', '恢复')}</button>
              : <><button data-act="relocate" onClick={actions?.onRelocate}>{tr('Relocate…', '重新定位…')}</button><button data-act="remove" onClick={actions?.onRemove}>{tr('Remove Reference', '移除引用')}</button></>}
          </div>
        </div>
      )}
      <div class="meta">
        <div class="name">{name}</div>
        <div class="sub">
          {isF ? `${data.childCount ?? 0} ${tr('items', '项')}${data.relTime ? ` · ${data.relTime}` : ''}` : <><span class="badge">{BADGE[data.type] ?? 'file'}</span>{data.relTime}</>}
        </div>
      </div>
    </div>
  );
}

const EXT: Record<string, FileType> = { md: 'md', json: 'json', js: 'js', ts: 'js', css: 'css', html: 'html', htm: 'html', png: 'png', jpg: 'png', jpeg: 'png', gif: 'png', webp: 'png', svg: 'png', pdf: 'pdf', kcanvas: 'canvas', kflow: 'flow', txt: 'txt', log: 'txt' };
export function guessType(path: string): FileType {
  const name = path.split('/').pop() || '';
  if (!name.includes('.')) return 'folder';
  return EXT[name.split('.').pop()!.toLowerCase()] ?? 'other';
}
