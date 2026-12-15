import { describe, it, expect, vi } from 'vitest';
import { createBridge, type Transport } from '../src/bridge/bridge';
import type { WebToNative } from '../src/bridge/schema';

const save = (id: string): WebToNative => ({ v: 1, type: 'doc.save', id, text: 'x', rev: '1' });

describe('bridge request/response', () => {
  it('uses the Promise returned by WKScriptMessageHandlerWithReply', async () => {
    const t: Transport = { postMessage: (m) => Promise.resolve({ echo: (m as { id: string }).id }) };
    const b = createBridge(() => t);
    await expect(b.request(save('a'))).resolves.toEqual({ echo: 'a' });
    expect(b.pending()).toBe(0);
  });

  it('correlates out-of-order `reply` messages by reqId', async () => {
    const sent: { reqId: number; id: string }[] = [];
    const b = createBridge(() => ({ postMessage: (m) => { sent.push(m as { reqId: number; id: string }); return undefined; } }));
    const p1 = b.request(save('one'));
    const p2 = b.request(save('two'));
    expect(sent.map((s) => s.id)).toEqual(['one', 'two']);
    expect(sent[0].reqId).not.toBe(sent[1].reqId);
    expect(b.pending()).toBe(2);
    await b.receive({ v: 1, type: 'reply', reqId: sent[1].reqId, ok: true, result: 'r2' });
    await b.receive({ v: 1, type: 'reply', reqId: sent[0].reqId, ok: true, result: 'r1' });
    await expect(p1).resolves.toBe('r1');
    await expect(p2).resolves.toBe('r2');
    expect(b.pending()).toBe(0);
  });

  it('rejects on an error reply and ignores unknown reqIds', async () => {
    const sent: { reqId: number }[] = [];
    const b = createBridge(() => ({ postMessage: (m) => { sent.push(m as { reqId: number }); } }));
    const p = b.request(save('a'));
    await b.receive({ v: 1, type: 'reply', reqId: 999, ok: true, result: 'nope' });
    expect(b.pending()).toBe(1);
    await b.receive({ v: 1, type: 'reply', reqId: sent[0].reqId, ok: false, error: 'disk full' });
    await expect(p).rejects.toThrow('disk full');
  });

  it('times out unanswered requests', async () => {
    vi.useFakeTimers();
    try {
      const b = createBridge(() => ({ postMessage: () => undefined }), { timeoutMs: 1000 });
      const p = b.request(save('a'));
      const check = expect(p).rejects.toThrow(/timed out/);
      vi.advanceTimersByTime(1001);
      await check;
      expect(b.pending()).toBe(0);
    } finally { vi.useRealTimers(); }
  });

  it('rejects immediately without a transport; post is a no-op', async () => {
    const b = createBridge(() => null);
    expect(() => b.post({ v: 1, type: 'ready', surface: 'code-editor' })).not.toThrow();
    await expect(b.request(save('a'))).rejects.toThrow(/no native transport/);
  });

  it('receive returns the first handler value (sync or async)', async () => {
    const b = createBridge(() => null);
    b.onMessage((m) => (m.type === 'doc.requestText' ? undefined : undefined));
    b.onMessage(async (m) => (m.type === 'find.run' ? { count: 3, index: m.index } : undefined));
    b.onMessage((m) => (m.type === 'doc.requestText' ? { text: 'hi' } : undefined));
    await expect(b.receive({ v: 1, type: 'find.run', query: 'q', index: 1 })).resolves.toEqual({ count: 3, index: 1 });
    await expect(b.receive({ v: 1, type: 'doc.requestText' })).resolves.toEqual({ text: 'hi' });
    await expect(b.receive({ v: 1, type: 'find.clear' })).resolves.toBeUndefined();
  });

  it('queues messages received before a handler registers', async () => {
    const b = createBridge(() => null);
    const p = b.receive({ v: 1, type: 'doc.requestText' });
    const off = b.onMessage(() => ({ text: 'late' }));
    await expect(p).resolves.toEqual({ text: 'late' });
    off();
  });
});
