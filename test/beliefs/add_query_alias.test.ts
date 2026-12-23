import assert from 'node:assert/strict';
import { test } from 'node:test';
import { addQueryAlias, CodexValidationError, listQueryAliases } from '../support/api.ts';
import { installSchema } from '../support/core.ts';
import { createInitializedCodexDb } from '../support/db.ts';

test('add_query_alias behavior', async () => {
	const db = await createInitializedCodexDb();
	try {
		installSchema(db);
		addQueryAlias(db, ' Class! ', 'Warrior', { now: 1 });
		addQueryAlias(db, 'class', 'warrior', { now: 2 });
		assert.deepEqual(listQueryAliases(db), [{ term: 'class', alias: 'warrior', createdAt: 1 }]);
		for (const [term, alias] of [
			['', 'x'],
			['two words', 'x'],
			['x', '!!!'],
			['x', 'two words'],
			['X', 'x'],
		] as const)
			assert.throws(() => addQueryAlias(db, term, alias), CodexValidationError);
	} finally {
		db.close();
	}
});
