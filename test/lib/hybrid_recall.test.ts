import { strictEqual } from 'node:assert/strict';
import { describe, it } from 'node:test';
import { hybridRecall } from '../support/core.ts';

describe('hybridRecall', () => {
	it('fuses semantic and lexical ranks', () => {
		const results = hybridRecall(
			new Float32Array([1, 0]),
			[
				{ id: 1, vector: new Float32Array([1, 0]), lexicalRank: 2 },
				{ id: 2, vector: new Float32Array([0, 1]), lexicalRank: 1 },
			],
			0,
		);
		strictEqual(results[0]?.id, 1);
	});
});
