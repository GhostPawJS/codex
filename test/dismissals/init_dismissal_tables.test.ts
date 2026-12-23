import { strictEqual } from 'node:assert/strict';
import { describe, it } from 'node:test';
import { installSchema } from '../support/core.ts';
import { openTestDatabase } from '../support/db.ts';

describe('initDismissalTables', () => {
	it('creates the dismissals table', async () => {
		const db = await openTestDatabase();
		installSchema(db);
		const row = db
			.prepare("SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'dismissals'")
			.get();
		strictEqual(row?.name, 'dismissals');
	});
});
