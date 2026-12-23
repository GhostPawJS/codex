import { deepStrictEqual } from 'node:assert/strict';
import { it } from 'node:test';
import { correctBelief, getBeliefDetail, remember } from '../support/api.ts';
import { createInitializedCodexDb } from '../support/db.ts';

it('a corrected belief reports the before and after claim pair', async () => {
	const db = await createInitializedCodexDb();
	const { id } = remember(db, { claim: 'old', source: 'explicit', category: 'fact' });
	const next = correctBelief(db, id, { claim: 'new' });
	deepStrictEqual(getBeliefDetail(db, next.id)?.versionDiff, { before: 'old', after: 'new' });
});
