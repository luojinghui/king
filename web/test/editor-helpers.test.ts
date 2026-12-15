import { describe, it, expect } from 'vitest';
import { findAll, wrapIndex } from '../src/shared/find';
import { detectLineSeparator } from '../src/shared/boot';
import { resolveLanguage, defaultSoftWrap } from '../src/code-editor/lang';

describe('find', () => {
  it('finds non-overlapping, case-insensitive matches', () => {
    expect(findAll('King king KING', 'king')).toEqual([0, 5, 10]);
    expect(findAll('aaaa', 'aa')).toEqual([0, 2]);
    expect(findAll('路线、路线', '路线')).toEqual([0, 3]);
    expect(findAll('abc', '')).toEqual([]);
    expect(findAll('King', 'king', true)).toEqual([]);
  });
  it('wraps the current index', () => {
    expect(wrapIndex(-1, 4)).toBe(3);
    expect(wrapIndex(4, 4)).toBe(0);
    expect(wrapIndex(2, 0)).toBe(0);
  });
});

describe('code editor helpers', () => {
  it('resolves languages from doc.load language or file name', () => {
    expect(resolveLanguage('json')).toBe('json');
    expect(resolveLanguage('js')).toBe('javascript');
    expect(resolveLanguage(undefined, 'a/b/App.TSX')).toBe('tsx');
    expect(resolveLanguage(undefined, 'config.yml')).toBe('yaml');
    expect(resolveLanguage('md', 'x.json')).toBe('markdown');
    expect(resolveLanguage('other', 'x.kflow')).toBe('json');
    expect(resolveLanguage(undefined, 'Makefile')).toBe('text');
    expect(defaultSoftWrap('markdown')).toBe(true);
    expect(defaultSoftWrap('json')).toBe(false);
  });
  it('detects a uniform line separator (byte-identical saves)', () => {
    expect(detectLineSeparator('a\r\nb\r\n')).toBe('\r\n');
    expect(detectLineSeparator('a\rb')).toBe('\r');
    expect(detectLineSeparator('a\nb')).toBeUndefined();
    expect(detectLineSeparator('a\r\nb\nc')).toBeUndefined();
    expect(detectLineSeparator('one line')).toBeUndefined();
  });
});
