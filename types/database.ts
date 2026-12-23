interface CodexRunResult {
	lastInsertRowid: number | bigint;
	changes?: number | bigint | undefined;
}
interface CodexStatement {
	run(...params: unknown[]): CodexRunResult;
	get<TRecord = Record<string, unknown>>(...params: unknown[]): TRecord | undefined;
	all<TRecord = Record<string, unknown>>(...params: unknown[]): TRecord[];
}
/**
 * SQLite dependency injected into every codex operation.
 * Node.js `DatabaseSync` satisfies this interface directly.
 */
type CodexDb = {
	exec(sql: string): void;
	prepare(sql: string): CodexStatement;
	close(): void;
};

export type { CodexDb, CodexRunResult, CodexStatement };
