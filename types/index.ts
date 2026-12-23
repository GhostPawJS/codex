/** @ghostpaw/codex: a local belief and memory engine on SQLite. */
import type { CodexDb } from './database.ts';

/** Creates the full standalone codex schema, including FTS and support tables. */
declare function initCodexTables(db: CodexDb): void;

export { initCodexTables };
export type { CodexDb };
export * from './errors.ts';
export * as errors from './errors.ts';
export * as read from './read.ts';
export type * from './skills/index.ts';
export * as skills from './skills/index.ts';
export type * from './soul.ts';
export * as soul from './soul.ts';
export type * from './tools/index.ts';
export * as tools from './tools/index.ts';
export type * from './types.ts';
export * as types from './types.ts';
export * as write from './write.ts';
