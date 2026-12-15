import { describe, it, expect } from 'vitest';
import { formatJSON, validateJSON, locate } from '../src/shared/json-format';

describe('formatJSON', () => {
  it('pretty-prints with 2 spaces and keeps the trailing newline', () => {
    const r = formatJSON('{"a":1,"b":[1,2,{"c":null}],"d":{},"e":[]}\n');
    expect(r).toEqual({ ok: true, text: '{\n  "a": 1,\n  "b": [\n    1,\n    2,\n    {\n      "c": null\n    }\n  ],\n  "d": {},\n  "e": []\n}\n' });
  });

  it('keeps tokens verbatim: key order, big numbers, escapes', () => {
    const src = '{"2":"b","1":"a","big":12345678901234567890,"f":1.50e+10,"s":"\\u00e9\\n\\"q\\""}';
    const r = formatJSON(src);
    expect(r.ok).toBe(true);
    if (r.ok) {
      expect(r.text).toBe('{\n  "2": "b",\n  "1": "a",\n  "big": 12345678901234567890,\n  "f": 1.50e+10,\n  "s": "\\u00e9\\n\\"q\\""\n}');
      expect(JSON.parse(r.text)).toEqual(JSON.parse(src));
    }
  });

  it('keeps CRLF line endings and a BOM', () => {
    const r = formatJSON('﻿{"a":[1]}\r\n');
    expect(r).toEqual({ ok: true, text: '﻿{\r\n  "a": [\r\n    1\r\n  ]\r\n}\r\n' });
  });

  it('is idempotent', () => {
    const once = formatJSON('[{"a":{"b":[true,false]}}]');
    expect(once.ok && formatJSON(once.text)).toEqual(once);
  });

  it('supports a custom indent', () => {
    expect(formatJSON('{"a":1}', '\t')).toEqual({ ok: true, text: '{\n\t"a": 1\n}' });
  });
});

describe('JSON error location', () => {
  const cases: [string, number, number, RegExp][] = [
    ['{\n  "name": "x",\n  "version": 1.0.0\n}', 3, 17, /Expected ',' or '}'/],
    ['{"a":1,}', 1, 8, /property name/],
    ['[1, 2', 1, 6, /Expected ',' or '\]'/],
    ['{"a": tru}', 1, 7, /Unexpected character "t"/],
    ['"abc', 1, 1, /Unterminated string/],
    ['{"a":"x\ny"}', 1, 8, /control character/],
    ['{} []', 1, 4, /after JSON value/],
    ['', 1, 1, /end of input/],
    ['{"a":01}', 1, 7, /Expected ',' or '}'/],
    ['{"a":-}', 1, 6, /Invalid number/],
    ["{'a':1}", 1, 2, /property name/],
  ];
  for (const [src, line, col, msg] of cases) {
    it(`${JSON.stringify(src)} → ${line}:${col}`, () => {
      const e = validateJSON(src);
      expect(e).not.toBeNull();
      expect({ line: e!.line, col: e!.col }).toEqual({ line, col });
      expect(e!.message).toMatch(msg);
      const r = formatJSON(src);
      expect(r.ok).toBe(false);
    });
  }

  it('accepts valid documents', () => {
    for (const s of ['{}', '[]', '0', '-0.5e-3', '"x"', 'true', ' null \n', '{"a":[{"b":"\\/"}]}']) expect(validateJSON(s)).toBeNull();
  });

  it('locate counts CRLF as one line break', () => {
    expect(locate('a\r\nb\nc', 5)).toEqual({ line: 3, col: 1 });
    expect(locate('ab', 1)).toEqual({ line: 1, col: 2 });
  });
});

describe('formatJSON relaxed (JS object literal)', () => {
  it('quotes keys, converts single quotes, drops trailing commas and comments', () => {
    const src = "{\n  a: 123, // note\n  'b-c': 'it\\'s \"x\"',\n  c: [ { f: .5, }, +1, 2., ],\n  /* x */ 中文: true,\n}";
    const r = formatJSON(src, 2, true);
    expect(r).toEqual({ ok: true, text: '{\n  "a": 123,\n  "b-c": "it\'s \\"x\\"",\n  "c": [\n    {\n      "f": 0.5\n    },\n    1,\n    2\n  ],\n  "中文": true\n}' });
  });

  it('formats the example from the editor', () => {
    const r = formatJSON('{\n  a: 123,\n  b: 12313,\n  c: [\n    {\n      f: 123\n    }\n  ]\n}', 2, true);
    expect(r.ok && JSON.parse(r.text)).toEqual({ a: 123, b: 12313, c: [{ f: 123 }] });
  });

  it('stays strict by default', () => {
    expect(validateJSON('{a: 1}')).not.toBeNull();
    expect(validateJSON('{a: 1}', true)).toBeNull();
    expect(validateJSON('{a: }', true)).not.toBeNull();
  });
});
