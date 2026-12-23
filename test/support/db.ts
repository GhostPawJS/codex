import { DatabaseSync } from 'node:sqlite';
import { type CodexDb, initCodexTables } from '@ghostpaw/codex';

/** An empty in-memory database with foreign keys enforced. */
export async function openTestDatabase(): Promise<CodexDb> {
	const db = new DatabaseSync(':memory:');
	db.exec('PRAGMA foreign_keys = ON');
	return db;
}

/** An in-memory database with the full codex schema. */
export async function createInitializedCodexDb(): Promise<CodexDb> {
	const db = await openTestDatabase();
	initCodexTables(db);
	return db;
}
