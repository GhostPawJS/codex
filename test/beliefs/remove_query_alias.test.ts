import assert from 'node:assert/strict';
import { test } from 'node:test';
import { addQueryAlias, CodexValidationError, removeQueryAlias } from '../support/api.ts';
import { createInitializedCodexDb } from '../support/db.ts';

test('remove_query_alias behavior', async () => {
	const db = await createInitializedCodexDb();
	try {
		addQueryAlias(db, 'class', 'warrior');
		assert.equal(removeQueryAlias(db, 'CLASS!', 'Warrior'), true);
		assert.equal(removeQueryAlias(db, 'class', 'warrior'), false);
		assert.throws(() => removeQueryAlias(db, 'x', 'x'), CodexValidationError);
	} finally {
		db.close();
	}
});
