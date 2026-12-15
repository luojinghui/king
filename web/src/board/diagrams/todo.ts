// To-do list node: geometry and immutable item edits.
import type { TodoItem } from '../../bridge/schema';

export const TODO = { w: 260, head: 46, row: 32, foot: 38, pad: 6, minW: 200, maxW: 560 } as const;

export const todoHeight = (count: number) => TODO.head + count * TODO.row + TODO.foot + TODO.pad;

export const todoProgress = (items: readonly TodoItem[]) => ({ done: items.filter((i) => i.done).length, total: items.length });

export function addItem(items: readonly TodoItem[], item: TodoItem, after?: string): TodoItem[] {
  const i = after ? items.findIndex((x) => x.id === after) : -1;
  return i < 0 ? [...items, item] : [...items.slice(0, i + 1), item, ...items.slice(i + 1)];
}

export const toggleItem = (items: readonly TodoItem[], id: string): TodoItem[] =>
  items.map((x) => (x.id === id ? (x.done ? { id: x.id, t: x.t } : { ...x, done: true }) : x));

export const renameItem = (items: readonly TodoItem[], id: string, t: string): TodoItem[] =>
  items.map((x) => (x.id === id ? { ...x, t } : x));

export const removeItem = (items: readonly TodoItem[], id: string): TodoItem[] => items.filter((x) => x.id !== id);
