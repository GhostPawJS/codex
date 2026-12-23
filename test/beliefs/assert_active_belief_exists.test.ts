import { throws } from 'node:assert/strict';
import { describe, it } from 'node:test';
import { assertActiveBeliefExists, installSchema } from '../support/core.ts';
import { openTestDatabase } from '../support/db.ts';

describe('assertActiveBeliefExists', () => {
	it('throws when an active belief does not exist', async () => {
		const db = await openTestDatabase();
		installSchema(db);
		throws(() => assertActiveBeliefExists(db, 1), /not found/i);
	});
});
