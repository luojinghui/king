import { describe, expect, it } from 'vitest';
import { commonBlock, joinBlocks, parseBlocks, plainText, setAllBlocks, toggleTodoLine, toHtml } from '../nodes/richMarkdown';

describe('rich text markdown', () => {
  const md = '# 标题\n## 二级\n正文 **粗** *斜* ~~删~~ ==亮== `code`\n1. 一\n2. 二\n- 点\n- [ ] 待办\n- [x] 完成';

  it('round-trips blocks', () => {
    const bs = parseBlocks(md);
    expect(bs.map((b) => b.type)).toEqual(['h1', 'h2', 'p', 'ol', 'ol', 'ul', 'todo', 'todo']);
    expect(bs[7].done).toBe(true);
    expect(joinBlocks(bs)).toBe(md);
  });

  it('renumbers ordered runs and treats legacy plain text as paragraphs', () => {
    expect(joinBlocks(parseBlocks('3. a\n7. b\nx\n1. c'))).toBe('1. a\n2. b\nx\n1. c');
    expect(parseBlocks('标题文字\n\n1、时间').map((b) => b.type)).toEqual(['p', 'p', 'p']);
  });

  it('escapes paragraphs that look like markers', () => {
    const s = joinBlocks([{ type: 'p', md: '# not heading' }]);
    expect(s).toBe('\\# not heading');
    expect(parseBlocks(s)[0]).toEqual({ type: 'p', md: '\\# not heading' });
    expect(plainText(s)).toBe('# not heading');
  });

  it('renders inline marks, nesting and unmatched markers', () => {
    expect(toHtml('a **b *c*** d')).toContain('a <b>b <i>c</i></b> d');
    expect(toHtml('*x **y***')).toContain('<i>x <b>y</b></i>');
    expect(toHtml('5 * 3 = 15')).toContain('5 * 3 = 15');
    expect(toHtml('`a*b*`')).toContain('<code>a*b*</code>');
    expect(toHtml('<x>')).toContain('&lt;x&gt;');
    expect(toHtml('- [x] ok', true)).toContain('data-done="1"><button class="rb-ck" data-ln="0"');
  });

  it('plain text strips markup', () => {
    expect(plainText(md)).toBe('标题\n二级\n正文 粗 斜 删 亮 code\n一\n二\n点\n待办\n完成');
  });

  it('whole-node transforms', () => {
    expect(setAllBlocks('a\n# b', 'todo')).toBe('- [ ] a\n- [ ] b');
    expect(commonBlock('- a\n- b')).toBe('ul');
    expect(commonBlock('- a\nb')).toBeNull();
    expect(toggleTodoLine('x\n- [ ] a', 1)).toBe('x\n- [x] a');
    expect(toggleTodoLine('x\n- [ ] a', 0)).toBe('x\n- [ ] a');
  });
});
