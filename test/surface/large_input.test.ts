import assert from 'node:assert/strict';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { runCli } from '../support/cli.ts';

// Lists this long overflow the call stack wherever a loop is really a recursion.
const size = 20_000;

test('a large import, its duplicates and a long query stay within the call stack', async () => {
	const dir = mkdtempSync(join(tmpdir(), 'codex-large-'));
	const db = ['--db', join(dir, 'test.db')];
	try {
		const items = Array.from({ length: size }, (_, index) =>
			JSON.stringify({
				claim: `topic ${index % 400}: weekly report ${index} arrived`,
				source: 'explicit',
				category: 'fact',
			}),
		);
		writeFileSync(join(dir, 'items.jsonl'), items.join('\n'));
		writeFileSync(join(dir, 'items.json'), `[${items.join(',')}]`);
		for (const file of ['items.jsonl', 'items.json']) {
			const imported = await runCli([
				'belief',
				'import',
				`@${join(dir, file)}`,
				'--json',
				'--compact',
				...db,
			]);
			assert.equal(imported.code, 0, imported.err.slice(0, 500));
			assert.equal(JSON.parse(imported.out).data.items.length, size);
		}

		const called = await runCli(['call', 'import_beliefs', '-', '--json', ...db], {
			input: `{"dryRun":true,"items":[${items.join(',')}]}`,
		});
		assert.equal(called.code, 0, called.err.slice(0, 500));
		assert.equal(JSON.parse(called.out).data.items.length, size);

		const duplicates = await runCli(['review', 'duplicates', '--limit', '100000', '--json', ...db]);
		assert.equal(duplicates.code, 0, duplicates.err.slice(0, 500));
		assert.ok(JSON.parse(duplicates.out).data.payload.data.length > size);

		const listed = await runCli(['review', 'list', '--limit', '100000', '--json', ...db]);
		assert.equal(JSON.parse(listed.out).data.payload.data.length, size);

		const words = Array.from({ length: 5000 }, (_, index) => `word${index}`).join(' ');
		const found = await runCli(['search', `report ${words}`, '--json', ...db]);
		assert.equal(found.code, 0, found.err.slice(0, 500));
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});
