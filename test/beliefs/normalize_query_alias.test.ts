import assert from 'node:assert/strict';
import { test } from 'node:test';
import { addQueryAlias, CodexValidationError } from '../support/api.ts';
import { normalizeQueryAlias } from '../support/core.ts';
import { createInitializedCodexDb } from '../support/db.ts';

test('normalize_query_alias behavior', async () => {
	const db = await createInitializedCodexDb();
	try {
		assert.deepEqual(normalizeQueryAlias(' Class! ', 'Warrior'), ['class', 'warrior']);
		assert.throws(() => addQueryAlias(db, 'two words', 'x'), CodexValidationError);
	} finally {
		db.close();
	}
});
