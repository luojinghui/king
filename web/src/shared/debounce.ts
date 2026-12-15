// Trailing-edge debounce with injectable timers (pure enough to unit test without fake clocks).
export interface Timers { set(fn: () => void, ms: number): unknown; clear(handle: unknown): void }
export const realTimers: Timers = {
  set: (fn, ms) => setTimeout(fn, ms),
  clear: (h) => clearTimeout(h as ReturnType<typeof setTimeout>),
};

export interface Debounced<A extends unknown[]> {
  (...args: A): void;
  /** Drop the pending call. */
  cancel(): void;
  /** Run the pending call now (no-op when nothing is pending). */
  flush(): void;
  pending(): boolean;
}

export function debounce<A extends unknown[]>(fn: (...args: A) => void, ms: number, timers: Timers = realTimers): Debounced<A> {
  let handle: unknown = null;
  let last: A | null = null;
  const run = () => { handle = null; const a = last; last = null; if (a) fn(...a); };
  const d = ((...args: A) => {
    last = args;
    if (handle !== null) timers.clear(handle);
    handle = timers.set(run, ms);
  }) as Debounced<A>;
  d.cancel = () => { if (handle !== null) timers.clear(handle); handle = null; last = null; };
  d.flush = () => { if (handle !== null) { timers.clear(handle); run(); } };
  d.pending = () => handle !== null;
  return d;
}

/** Leading+trailing throttle for scroll reporting. */
export function throttle<A extends unknown[]>(fn: (...args: A) => void, ms: number, timers: Timers = realTimers): (...args: A) => void {
  let wait = false; let queued: A | null = null;
  const tick = () => {
    if (queued) { const a = queued; queued = null; fn(...a); timers.set(tick, ms); } else wait = false;
  };
  return (...args: A) => {
    if (wait) { queued = args; return; }
    wait = true; fn(...args); timers.set(tick, ms);
  };
}
