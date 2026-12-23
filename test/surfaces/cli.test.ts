import assert from 'node:assert/strict';
import { existsSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { type TestContext, test } from 'node:test';
import { runCli } from '../support/cli.ts';

function fixture(t: TestContext) {
	const dir = mkdtempSync(join(tmpdir(), 'codex-command-'));
	t.after(() => rmSync(dir, { recursive: true, force: true }));
	const path = join(dir, 'test.db');
	return {
		dir,
		path,
		invoke: (args: string[], input = '') => runCli([...args, '--db', path], { input }),
	};
}
const belief = { claim: 'Tabs', source: 'explicit', category: 'preference' };
const flags = ['--source', 'explicit', '--category', 'preference'];

test('informational commands do not open a database', async (t) => {
	const { invoke, path } = fixture(t);
	for (const args of [
		[],
		['--help'],
		['-h'],
		['help'],
		['--version'],
		['-v'],
		['-V'],
		['version'],
		['tools'],
		['tools', '--json'],
		['describe', 'search-codex'],
		['describe', 'search_codex'],
		['skill'],
	]) {
		const result = await invoke(args);
		assert.equal(result.code, 0, args.join(' '));
		assert.ok(result.out);
	}
	assert.equal(existsSync(path), false);
});

test('CLI coerces schema flags, aliases, arrays, booleans and global options', async (t) => {
	const { invoke } = fixture(t);
	for (const claim of ['One', 'Two'])
		assert.equal((await invoke(['remember-belief', '--claim', claim, ...flags])).code, 0);
	const merged = await invoke([
		'revise-belief',
		'--action',
		'merge',
		'--belief-ids',
		'1',
		'--belief-ids',
		'2',
		'--claim',
		'Both',
		'--certainty=0.5',
		'--json',
		'--compact',
	]);
	assert.equal(merged.code, 0, merged.err);
	assert.equal(merged.out.trim().split('\n').length, 1);
	const { data } = JSON.parse(merged.out);
	assert.equal(data.belief.certainty, 0.5);
	for (const flag of ['--cross-entity', '--cross_entity', '--crossEntity'])
		assert.equal((await invoke(['review_codex', '--view=duplicates', flag, '--json'])).code, 0);
});

test('CLI JSON args and stdin, errors, clarification and usage exit codes', async (t) => {
	const { invoke, path } = fixture(t);
	for (const value of ['[]', '{}', '{"claim":1,"source":"explicit","category":"fact"}', '{']) {
		const result = await invoke(['call', 'remember_belief', value]);
		assert.equal(result.code, 2, value);
		assert.ok(result.err);
		assert.equal(result.out, '');
	}
	assert.equal(existsSync(path), false);
	const input = JSON.stringify(belief);
	for (const args of [
		['call', 'remember_belief', input],
		['call', 'remember-belief', '-'],
		['call', 'remember_belief'],
	])
		assert.equal((await invoke(args, input)).code, 0);
	assert.equal((await invoke(['call', 'inspect_codex_item', '{"beliefId":9}'])).code, 3);
	const clarify = '{"action":"correct","beliefId":1}';
	assert.equal((await invoke(['call', 'revise_belief', clarify])).code, 2);
	for (const args of [['unknown'], ['search_codex', '--bad', '1'], ['search_codex', '--query']])
		assert.equal((await invoke(args)).code, 2);
	assert.equal((await runCli(['--db'])).code, 2);
});

test('unexpected failures exit 70 in every form and leave the file alone', async (t) => {
	const { dir } = fixture(t);
	const path = join(dir, 'broken.db');
	writeFileSync(path, 'this is not a database, and it is long enough to be read as one'.repeat(20));
	for (const args of [
		['belief', 'add', 'Tabs', ...flags],
		['call', 'remember_belief', JSON.stringify(belief)],
	]) {
		const result = await runCli([...args, '--db', path]);
		assert.equal(result.code, 70);
		assert.match(result.err, /not a database/);
	}
});

test('noun verb commands use schema parsing, help, JSON, quiet and stdin', async (t) => {
	const { invoke } = fixture(t);
	const added = await invoke(['belief', 'add', 'Tabs', ...flags, '--json']);
	assert.equal(added.code, 0);
	assert.equal(JSON.parse(added.out).data.belief.claim, 'Tabs');
	const overridden = await invoke(
		['belief', 'add', '-', '--claim', 'Spaces', '--json'],
		JSON.stringify(belief),
	);
	assert.equal(overridden.code, 0, overridden.err);
	assert.equal(JSON.parse(overridden.out).data.belief.claim, 'Spaces');
	assert.equal((await invoke(['review', 'status', '--quiet'])).out, '');
	assert.match((await invoke(['belief', 'add', '--help'])).out, /--claim/);
	assert.match((await invoke(['help', 'belief'])).out, /belief add/);
	for (const shell of ['bash', 'zsh', 'fish'])
		assert.match((await invoke(['completions', shell])).out, /belief/);
	const bad = await invoke(['belief', 'add', 'x', ...flags, '--certainty=bad', '--json']);
	assert.equal(bad.code, 2);
	assert.equal(JSON.parse(bad.out).error.code, 'usage_error');
	assert.equal((await invoke(['belief', 'add', '-'], JSON.stringify(belief))).code, 0);
	assert.equal((await invoke(['belief', 'add', '-', ...flags], '{bad')).code, 2);
});

test('error results preserve JSON and map to exit codes', async (t) => {
	const { invoke } = fixture(t);
	assert.equal((await invoke(['belief', 'add', 'Tabs', ...flags])).code, 0);
	const missing = await invoke(['belief', 'confirm', '9', '--json']);
	assert.equal(missing.code, 3);
	assert.equal(JSON.parse(missing.out).error.code, 'not_found');
	assert.match(missing.err, /9/);
});

test('database paths beginning with dashes follow the named-flag rule in both CLI forms', async (t) => {
	const { dir } = fixture(t);
	const cwd = dir;
	for (const args of [
		['belief', 'add', 'Tabs', ...flags],
		['remember_belief', '--claim', 'Tabs', ...flags],
	]) {
		const result = await runCli([...args, '--db', '--123.db'], { cwd });
		assert.equal(result.code, 0, result.err);
		assert.equal(existsSync(join(dir, '--123.db')), true);
		assert.equal((await runCli([...args, '--db', '--quiet'], { cwd })).code, 2);
	}
});
