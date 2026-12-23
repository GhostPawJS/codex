import assert from 'node:assert/strict';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { runCli } from '../support/cli.ts';
import { CliRefusal, parseCliArgs } from '../support/core.ts';

test('parser supports flags, aliases, arrays, files and positionals', () => {
	const dir = mkdtempSync(join(tmpdir(), 'cli-args-'));
	try {
		writeFileSync(join(dir, 'value'), '{"x":1}');
		assert.deepEqual(
			parseCliArgs(
				[
					'--min-score=2.5',
					'--no-enabled',
					'--tag',
					'a',
					'--tag=b',
					'-c',
					`@${join(dir, 'value')}`,
					'--',
					'-literal',
				],
				{
					flags: [
						{ name: 'min-score', type: 'number' },
						{ name: 'enabled', type: 'boolean' },
						{ name: 'tag', type: 'string', repeated: true },
						{ name: 'config', short: 'c', type: 'json', file: true },
					],
					positionals: [{ name: 'query', type: 'string' }],
				},
			),
			{ minScore: 2.5, enabled: false, tag: ['a', 'b'], config: { x: 1 }, query: '-literal' },
		);
	} finally {
		rmSync(dir, { recursive: true });
	}
});
test('parser reports usage errors and help renders the schema', async () => {
	const spec = { flags: [{ name: 'limit', type: 'integer' as const, enum: [1, 2] }] };
	for (const args of [
		['--limit'],
		['--limit', 'no'],
		['--limit=1.5'],
		['--limit=3'],
		['--limti=1'],
	])
		assert.throws(() => parseCliArgs(args, spec), CliRefusal);
	const missing = await runCli(['search']);
	assert.equal(missing.code, 2);
	assert.match(missing.err, /Missing required argument: query/);
	const { out } = await runCli(['belief', 'add', '--help']);
	assert.match(out, /--source {2}string \(explicit\|observed\|distilled\|inferred\).*\(required\)/);
	assert.deepEqual(
		parseCliArgs(['1', '2'], {
			positionals: [{ name: 'ids', type: 'integer', repeated: true }],
		}),
		{ ids: [1, 2] },
	);
});

test('flag values may start with dashes unless they look like a flag', () => {
	const spec = { flags: [{ name: 'claim', type: 'string' as const }] };
	for (const claim of ['---', '--', '--123', '--!', '-value', '---\nname: x\n---', '-5'])
		assert.deepEqual(parseCliArgs(['--claim', claim], spec), { claim });
	for (const flag of ['--other', '--Other'])
		assert.throws(() => parseCliArgs(['--claim', flag], spec), /Missing value: --claim/);
});

test('file-capable arguments opt in; literal arguments retain every leading at sign', () => {
	const dir = mkdtempSync(join(process.cwd(), '.file-values-'));
	try {
		const path = join(dir, 'value');
		writeFileSync(path, 'long\nvalue\n');
		const spec = {
			flags: [{ name: 'claim', type: 'string' as const, file: true }],
		};
		assert.equal(parseCliArgs(['--claim', `@${path}`], spec).claim, 'long\nvalue\n');
		assert.equal(parseCliArgs(['--claim', '@@text'], spec).claim, '@text');
		for (const value of ['@', `@${path}-missing`])
			assert.throws(
				() => parseCliArgs(['--claim', value], spec),
				(error: unknown) => error instanceof CliRefusal && error.exitCode === 2,
			);
		const literal = { flags: [{ name: 'claim', type: 'string' as const }] };
		for (const value of ['@fox said hi', '@@x', '@-', '@'])
			assert.equal(parseCliArgs(['--claim', value], literal).claim, value);
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});

test('file-capable @- reads stdin bytes', async () => {
	const input = '{"claim":"first","source":"explicit","category":"fact"}\n';
	const { code, out, err } = await runCli(
		['belief', 'import', '@-', '--json', '--db', ':memory:'],
		{ input: input + input.replace('first', 'second') },
	);
	assert.equal(code, 0, err);
	assert.equal(JSON.parse(out).data.items.length, 2);
});
