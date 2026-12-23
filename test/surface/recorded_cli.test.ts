import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { describe, it } from 'node:test';
import { type CliResult, clockIsFixed } from '../support/cli.ts';
import { play, sessions } from './recorded_sessions.ts';

const recorded: Record<string, CliResult[]> = JSON.parse(
	readFileSync(new URL('./recorded_cli.json', import.meta.url), 'utf8'),
);

describe('output recorded from 0.8.0', { concurrency: true, skip: clockIsFixed }, () => {
	for (const [name, steps] of Object.entries(sessions))
		it(name, async () => {
			const results = await play(name);
			for (const [index, [args]] of steps.entries())
				assert.deepEqual(results[index], recorded[name]?.[index], args.join(' '));
		});
});
