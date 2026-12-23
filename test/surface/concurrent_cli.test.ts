import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { runCli } from '../support/cli.ts';

test('reads succeed while other processes open, write and close the database', async () => {
	const dir = mkdtempSync(join(tmpdir(), 'codex-concurrent-'));
	const db = ['--db', join(dir, 'test.db')];
	const add = (claim: string) =>
		runCli(['belief', 'add', claim, '--source', 'explicit', '--category', 'fact', ...db]);
	try {
		assert.equal((await add('Seed writer')).code, 0);
		const loop = async (run: (index: number) => ReturnType<typeof runCli>) => {
			for (let index = 0; index < 15; index++) {
				const result = await run(index);
				assert.equal(result.code, 0, result.err);
			}
		};
		await Promise.all([
			loop((index) => add(`First writer item ${index}`)),
			loop((index) => add(`Second writer item ${index}`)),
			loop(() => runCli(['search', 'writer', ...db])),
			loop(() => runCli(['search', 'writer', ...db])),
		]);
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});
