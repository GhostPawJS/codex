import { strictEqual } from 'node:assert/strict';
import { describe, it } from 'node:test';
import { installSchema, isPairDismissed, recordDismissal } from '../support/core.ts';
import { openTestDatabase } from '../support/db.ts';

describe('isPairDismissed', () => {
	it('checks whether a pair is currently suppressed', async () => {
		const db = await openTestDatabase();
		installSchema(db);
		recordDismissal(db, 1, 2, 1_000);
		strictEqual(isPairDismissed(db, 2, 1, 1_001), true);
		strictEqual(isPairDismissed(db, 2, 1, 10_000_000_000), false);
	});
});
