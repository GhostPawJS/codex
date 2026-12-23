import { strictEqual } from 'node:assert/strict';
import { describe, it } from 'node:test';
import { reciprocalRank } from '../support/core.ts';

describe('reciprocalRank', () => {
	it('rewards better ranks', () => {
		strictEqual(reciprocalRank(1) > reciprocalRank(10), true);
	});
});
