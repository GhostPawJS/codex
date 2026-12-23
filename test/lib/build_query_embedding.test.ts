import { strictEqual } from 'node:assert/strict';
import { describe, it } from 'node:test';
import { buildQueryEmbedding } from '../support/core.ts';

describe('buildQueryEmbedding', () => {
	it('builds deterministic normalized vectors', () => {
		const a = buildQueryEmbedding('GraphQL API');
		const b = buildQueryEmbedding('GraphQL API');
		strictEqual(a.length, 256);
		strictEqual(Array.from(a).join(','), Array.from(b).join(','));
	});

	it('returns a zero vector for empty input', () => {
		const vector = buildQueryEmbedding('   ');
		strictEqual(vector.length, 256);
		strictEqual(
			vector.every((value) => value === 0),
			true,
		);
	});
});

it('weights query token buckets without changing stored embedding defaults', () => {
	const weighted = buildQueryEmbedding(
		'fox warrior',
		new Map([
			['fox', 0],
			['warrior', 1],
		]),
	);
	strictEqual(Array.from(weighted).join(','), Array.from(buildQueryEmbedding('warrior')).join(','));
});
