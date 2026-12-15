// JSON validation with exact error locations and a token-preserving pretty printer.
// Own parser rather than JSON.parse: WebKit's error messages carry no position, and re-serializing
// parsed values would reorder integer-like keys and lose big-number precision.

export interface JsonError { message: string; offset: number; line: number; col: number }
export type FormatResult = { ok: true; text: string } | { ok: false; error: JsonError };

/** 1-based line and column (UTF-16 code units) of `offset`. \r\n counts as one break. */
export function locate(text: string, offset: number): { line: number; col: number } {
  let line = 1; let start = 0;
  const end = Math.min(offset, text.length);
  for (let i = 0; i < end; i++) {
    const c = text.charCodeAt(i);
    if (c === 10) { line++; start = i + 1; } else if (c === 13 && text.charCodeAt(i + 1) !== 10) { line++; start = i + 1; }
  }
  return { line, col: end - start + 1 };
}

class Fail extends Error { constructor(message: string, public offset: number) { super(message); } }

const NUM = /-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?/y;
// Relaxed (JS literal) numbers: leading '+', '.5', '5.'.
const LOOSE_NUM = /([+-]?)(\d*)(?:\.(\d*))?([eE][+-]?\d+)?/y;
const IDENT = /[\p{L}_$][\p{L}\p{Mn}\p{Nd}_$]*|\d+/uy;
const describe = (c: string | undefined) => (c === undefined ? 'end of input' : `character ${JSON.stringify(c)}`);

/**
 * Parses `text`, returning the pretty-printed form. Throws Fail on invalid input.
 * `relaxed` accepts JavaScript object-literal syntax (unquoted keys, single quotes, trailing commas,
 * comments, loose numbers) and always emits strict JSON.
 */
function run(text: string, indent: string, eol: string, relaxed = false): string {
  let i = text.charCodeAt(0) === 0xfeff ? 1 : 0;
  const ws = () => {
    while (i < text.length) {
      const c = text[i];
      if (c === ' ' || c === '\t' || c === '\n' || c === '\r') { i++; continue; }
      if (relaxed && c === '/' && text[i + 1] === '/') { while (i < text.length && text[i] !== '\n') i++; continue; }
      if (relaxed && c === '/' && text[i + 1] === '*') {
        const end = text.indexOf('*/', i + 2);
        if (end < 0) throw new Fail('Unterminated comment', i);
        i = end + 2; continue;
      }
      break;
    }
  };
  const expect = (what: string): never => { throw new Fail(`Expected ${what} but found ${describe(text[i])}`, i); };

  /** Single-quoted string → double-quoted JSON string. */
  const sstr = (): string => {
    const start = i++;
    let out = '"';
    while (i < text.length) {
      const c = text[i];
      if (c === "'") { i++; return out + '"'; }
      if (c === '"') { out += '\\"'; i++; continue; }
      if (c === '\\') {
        const e = text[i + 1];
        if (e === "'") { out += "'"; i += 2; continue; }
        if (e === 'u') {
          if (!/^[0-9a-fA-F]{4}$/.test(text.slice(i + 2, i + 6))) throw new Fail('Invalid \\u escape in string', i);
          out += text.slice(i, i + 6); i += 6; continue;
        }
        if (e !== undefined && '"\\/bfnrt'.includes(e)) { out += c + e; i += 2; continue; }
        throw new Fail('Invalid escape in string', i);
      }
      if (c.charCodeAt(0) < 0x20) throw new Fail('Unescaped control character in string', i);
      out += c; i++;
    }
    throw new Fail('Unterminated string', start);
  };

  const key = (): string | null => {
    if (text[i] === '"') return str();
    if (!relaxed) return null;
    if (text[i] === "'") return sstr();
    IDENT.lastIndex = i;
    const m = IDENT.exec(text);
    if (!m) return null;
    i += m[0].length;
    return JSON.stringify(m[0]);
  };

  const str = (): string => {
    const start = i++;
    while (i < text.length) {
      const c = text.charCodeAt(i);
      if (c === 34) { i++; return text.slice(start, i); }
      if (c === 92) {
        const e = text[i + 1];
        if (e === 'u') {
          if (!/^[0-9a-fA-F]{4}$/.test(text.slice(i + 2, i + 6))) throw new Fail('Invalid \\u escape in string', i);
          i += 6;
        } else if (e !== undefined && '"\\/bfnrt'.includes(e)) i += 2;
        else throw new Fail('Invalid escape in string', i);
        continue;
      }
      if (c < 0x20) throw new Fail('Unescaped control character in string', i);
      i++;
    }
    throw new Fail('Unterminated string', start);
  };

  const value = (depth: number): string => {
    ws();
    const c = text[i];
    const pad = (d: number) => eol + indent.repeat(d);
    if (c === '{') {
      i++; ws();
      if (text[i] === '}') { i++; return '{}'; }
      const parts: string[] = [];
      for (;;) {
        ws();
        if (relaxed && text[i] === '}') { i++; break; }
        const k = key();
        if (k === null) expect(parts.length ? 'property name' : "property name or '}'");
        ws();
        if (text[i] !== ':') expect("':'");
        i++;
        parts.push(`${k}: ${value(depth + 1)}`);
        ws();
        if (text[i] === ',') { i++; continue; }
        if (text[i] === '}') { i++; break; }
        expect("',' or '}'");
      }
      return '{' + parts.map((p) => pad(depth + 1) + p).join(',') + pad(depth) + '}';
    }
    if (c === '[') {
      i++; ws();
      if (text[i] === ']') { i++; return '[]'; }
      const parts: string[] = [];
      for (;;) {
        ws();
        if (relaxed && text[i] === ']') { i++; break; }
        parts.push(value(depth + 1));
        ws();
        if (text[i] === ',') { i++; continue; }
        if (text[i] === ']') { i++; break; }
        expect("',' or ']'");
      }
      return '[' + parts.map((p) => pad(depth + 1) + p).join(',') + pad(depth) + ']';
    }
    if (c === '"') return str();
    if (relaxed && c === "'") return sstr();
    if (relaxed && (c === '+' || c === '-' || c === '.' || (c !== undefined && c >= '0' && c <= '9'))) {
      LOOSE_NUM.lastIndex = i;
      const m = LOOSE_NUM.exec(text);
      if (!m || (!m[2] && !m[3])) throw new Fail('Invalid number', i);
      i += m[0].length;
      const int = (m[2] || '0').replace(/^0+(?=\d)/, '');
      return (m[1] === '-' ? '-' : '') + int + (m[3] ? '.' + m[3] : '') + (m[4] ?? '');
    }
    if (c === '-' || (c !== undefined && c >= '0' && c <= '9')) {
      NUM.lastIndex = i;
      const m = NUM.exec(text);
      if (!m || m[0] === '-') throw new Fail('Invalid number', i);
      i += m[0].length;
      return m[0];
    }
    for (const lit of ['true', 'false', 'null']) {
      if (text.startsWith(lit, i)) { i += lit.length; return lit; }
    }
    if (c === undefined) throw new Fail('Unexpected end of input', i);
    throw new Fail(`Unexpected ${describe(c)}`, i);
  };

  const out = value(0);
  ws();
  if (i < text.length) throw new Fail(`Unexpected ${describe(text[i])} after JSON value`, i);
  return out;
}

const toError = (text: string, e: unknown): JsonError => {
  if (e instanceof Fail) return { message: e.message, offset: e.offset, ...locate(text, e.offset) };
  if (e instanceof RangeError) return { message: 'JSON is nested too deeply', offset: 0, line: 1, col: 1 };
  throw e;
};

/** null when `text` is valid JSON, else the first error with its location. */
export function validateJSON(text: string, relaxed = false): JsonError | null {
  try { run(text, '', '', relaxed); return null; } catch (e) { return toError(text, e); }
}

/**
 * Pretty-prints JSON keeping every token verbatim (key order, number spelling, string escapes).
 * Keeps a leading BOM, the file's line-ending style, and whether it ended with a newline.
 */
export function formatJSON(text: string, indent: number | string = 2, relaxed = false): FormatResult {
  const ind = typeof indent === 'number' ? ' '.repeat(indent) : indent;
  const eol = /\r\n/.test(text) ? '\r\n' : '\n';
  try {
    const body = run(text, ind, eol, relaxed);
    const bom = text.charCodeAt(0) === 0xfeff ? '﻿' : '';
    const trailing = /\r?\n$/.test(text) ? eol : '';
    return { ok: true, text: bom + body + trailing };
  } catch (e) {
    return { ok: false, error: toError(text, e) };
  }
}
