import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { describe, it } from 'node:test';
import { answer, cases } from './recorded_library.ts';

const recorded = JSON.parse(
	readFileSync(new URL('./recorded_library.json', import.meta.url), 'utf8'),
);

describe('answers recorded from 0.8.0', () => {
	for (const name of Object.keys(cases))
		it(name, () => assert.deepEqual(answer(name), recorded[name]));
});
