import assert from 'node:assert/strict';
import { existsSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { runCli } from '../support/cli.ts';

test('default database notice is stderr-only, suppressible and limited to database commands', async () => {
	const home = mkdtempSync(join(tmpdir(), 'codex-home-'));
	const path = join(home, '.ghostpaw', 'codex.db');
	const invoke = async (args: string[], env: Record<string, string> = {}) => {
		const result = await runCli(args, {
			env: { HOME: home, GHOSTPAW_CODEX_DB: undefined, GHOSTPAW_QUIET: undefined, ...env },
		});
		assert.equal(result.code, 0, result.err);
		return result;
	};
	try {
		for (const args of [
			['help'],
			['version'],
			['tools'],
			['describe', 'search_codex'],
			['skill'],
			['completions', 'bash'],
			['search', '--help'],
		])
			assert.equal((await invoke(args)).err, '');
		assert.equal(existsSync(path), false);
		await invoke(['migrate', '--quiet']);
		assert.equal(existsSync(path), true);
		const normal = await invoke(['search', 'memory']);
		assert.equal(normal.err, `using default db ${path}\n`);
		assert.equal((await invoke(['search', 'memory', '--quiet'])).err, '');
		const silent = await invoke(['search', 'memory'], { GHOSTPAW_QUIET: '1' });
		assert.equal(silent.err, '');
		assert.equal(silent.out, normal.out);
		assert.equal((await invoke(['search', 'memory', '--db', ':memory:'])).err, '');
		assert.equal((await invoke(['search', 'memory'], { GHOSTPAW_CODEX_DB: ':memory:' })).err, '');
		assert.equal((await invoke(['call', 'search_codex', '{"query":"memory"}'])).err, normal.err);
		assert.equal((await invoke(['alias', 'list'])).err, normal.err);
	} finally {
		rmSync(home, { recursive: true, force: true });
	}
});
