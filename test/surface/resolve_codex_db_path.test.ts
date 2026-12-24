import assert from 'node:assert/strict';
import { join, resolve } from 'node:path';
import { test } from 'node:test';
import { home, runCli } from '../support/cli.ts';

async function shown(args: string[], environment: string | undefined) {
	const { out } = await runCli([...args, '--help'], { env: { GHOSTPAW_CODEX_DB: environment } });
	return /^Database: (.*)$/m.exec(out)?.[1];
}

test('database path precedence is flag, environment, home default', async () => {
	assert.equal(await shown(['--db', 'flag.db'], 'env'), resolve('flag.db'));
	assert.equal(await shown([], 'env'), resolve('env'));
	assert.equal(await shown([], undefined), join(home, '.ghostpaw', 'codex.db'));
});

test('empty environment path uses the default', async () => {
	assert.equal(await shown([], ''), await shown([], undefined));
});
