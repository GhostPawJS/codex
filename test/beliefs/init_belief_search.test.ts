import { strictEqual } from 'node:assert/strict';
import { describe, it } from 'node:test';
import { installSchema } from '../support/core.ts';
import { openTestDatabase } from '../support/db.ts';

describe('initBeliefSearch', () => {
	it('creates the external content fts table', async () => {
		const db = await openTestDatabase();
		installSchema(db);
		installSchema(db);
		const row = db
			.prepare("SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'beliefs_fts'")
			.get();
		strictEqual(row?.name, 'beliefs_fts');
	});
});
