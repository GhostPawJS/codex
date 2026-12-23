import { strictEqual } from 'node:assert/strict';
import { describe, it } from 'node:test';
import { installSchema, recordDismissal } from '../support/core.ts';
import { openTestDatabase } from '../support/db.ts';

describe('recordDismissal', () => {
	it('records and backs off dismissed pairs', async () => {
		const db = await openTestDatabase();
		installSchema(db);
		const first = recordDismissal(db, 5, 2, 1_000);
		const second = recordDismissal(db, 2, 5, 1_000);
		strictEqual(first.belief_a, 2);
		strictEqual(second.dismiss_count, 2);
		strictEqual(second.resurface_after > first.resurface_after, true);
	});
});
