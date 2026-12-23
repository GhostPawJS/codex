import assert from 'node:assert/strict';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { PassThrough, Readable } from 'node:stream';
import { type TestContext, test } from 'node:test';
import { runToolCli } from '../surfaces/cli.ts';
import { codexCliOptions } from './codex_cli_options.ts';

function fixture(t: TestContext) {
	const dir = mkdtempSync(join(tmpdir(), 'codex-show-'));
	t.after(() => rmSync(dir, { recursive: true, force: true }));
	return {
		dir,
		run: async (...args: string[]) => {
			const out = new PassThrough(),
				err = new PassThrough();
			let stdout = '',
				stderr = '';
			out.on('data', (chunk) => {
				stdout += chunk;
			});
			err.on('data', (chunk) => {
				stderr += chunk;
			});
			const status = await runToolCli(['--db', join(dir, 'db'), ...args], {
				...codexCliOptions,
				stdin: Readable.from([]),
				stdout: out,
				stderr: err,
			});
			return { status, stdout, stderr };
		},
	};
}

test('show aliases preserve single results and keep ordered multi-id hits and misses', async (t) => {
	const { run } = fixture(t);
	for (const claim of ['First', 'Second'])
		assert.equal(
			(await run('belief', 'add', claim, '--source', 'explicit', '--category', 'fact')).status,
			0,
		);
	for (const path of [['show'], ['get'], ['belief', 'show']]) {
		assert.equal((await run(...path, '1')).stdout, (await run('belief', 'show', '1')).stdout);
		assert.equal(JSON.parse((await run(...path, '1', '--json')).stdout).data.detail.id, 1);
		const batch = await run(...path, '2', '99', '1', '--json');
		assert.equal(batch.status, 3);
		const { ok, data } = JSON.parse(batch.stdout);
		assert.equal(ok, false);
		assert.deepEqual(
			data.beliefs.map((b: { detail?: { id: number }; id?: number }) => b.detail?.id ?? b.id),
			[2, 99, 1],
		);
		assert.equal(data.beliefs[1].error.code, 'not_found');
		assert.match((await run(...path, '2', '1')).stdout, /Second[\s\S]*\n\n[\s\S]*First/);
		assert.match((await run(...path, '--help')).stdout, /Exit 3/);
	}
});

test('unknown command emits one JSON error and search help locates hits', async (t) => {
	const { run } = fixture(t);
	const bad = await run('belief', '39', '--json');
	assert.equal(bad.status, 2);
	assert.equal(JSON.parse(bad.stdout).error.code, 'usage_error');
	assert.match(bad.stderr, /--help/);
	assert.match((await run('search', '--help')).stdout, /data\.results/);
});

test('import suggests @path and reports indexed rollback reasons and valid sources', async (t) => {
	const { dir, run } = fixture(t);
	const path = join(dir, 'batch.json');
	const item = { claim: 'First', source: 'explicit', category: 'fact' };
	writeFileSync(path, JSON.stringify([item, { ...item, source: 'documented' }]));
	assert.ok((await run('belief', 'import', path)).stderr.includes(`Did you mean @${path}?`));
	const bad = await run('belief', 'import', `@${path}`, '--json');
	assert.equal(bad.status, 2);
	assert.match(
		bad.stderr,
		/^No items were persisted\. Item 1: Unsupported belief source: documented\. Valid sources: [a-z, ]+\.\nCorrect the indexed item errors and retry the whole batch\.\n$/,
	);
	const sources = 'explicit, observed, distilled, inferred';
	assert.ok(JSON.parse(bad.stdout).error.message.includes(sources));
	assert.ok((await run('belief', 'import', '--help')).stdout.includes(sources));
	assert.equal((await run('show', '1')).status, 3);
});

test('quiet preserves JSON for command and tool reads, errors and informational output', async (t) => {
	const { run } = fixture(t);
	assert.equal((await run('migrate')).status, 0);
	for (const args of [
		['search', 'dunes'],
		['belief', 'show', '1'],
		['get', '1', '2'],
		['alias', 'list'],
		...['list', 'flags', 'log', 'trends', 'duplicates', 'status'].map((view) => ['review', view]),
		['tools'],
		['describe', 'search_codex'],
		['version'],
		['--version'],
		['skill', '--list'],
		['help'],
		['completions', 'bash'],
		['call', 'search_codex', '{"query":"dunes"}'],
		['search_codex', '--query', 'dunes'],
		['search', '--unknown'],
		['migrate'],
	]) {
		const normal = await run(...args, '--json');
		JSON.parse(normal.stdout);
		const quiet = await run(...args, '-j', '-q');
		assert.equal(quiet.status, normal.status, args.join(' '));
		assert.equal(quiet.stdout, normal.stdout, args.join(' '));
	}
});

test('plain claims show recall scores and 200 characters, JSON retains full claims', async (t) => {
	const { run, dir } = fixture(t);
	const claim = `dunes\n${'🌊'.repeat(205)}`;
	assert.equal(
		(await run('belief', 'add', '-c', claim, '--category', 'fact', '--source', 'explicit', '-q'))
			.stdout,
		'1\n',
	);
	// Keep freshness at 1 across independent invocations.
	const db = new DatabaseSync(join(dir, 'db'));
	try {
		db.exec('UPDATE beliefs SET verified_at=verified_at+60000');
	} finally {
		db.close();
	}
	const query = ['search', 'dunes'];
	const normal = await run(...query, '--json');
	const hit = JSON.parse(normal.stdout).data.results[0];
	assert.equal(hit.claim, claim);
	assert.equal((await run(...query, '-q')).stdout, '1\n');
	for (const extra of [[], ['-q']]) {
		assert.equal(
			(await run(...query, '--claims', ...extra)).stdout,
			`1 | ${hit.recallScore.toFixed(2)} | dunes ${'🌊'.repeat(194)}\n`,
		);
		assert.equal((await run(...query, '--json', '--claims', ...extra)).stdout, normal.stdout);
	}
	assert.match((await run('search', '--help')).stdout, /--claims +boolean .*recall score.*200/);
	const previous = process.env.GHOSTPAW_OUTPUT;
	try {
		process.env.GHOSTPAW_OUTPUT = 'json';
		assert.equal((await run(...query, '--quiet')).stdout, normal.stdout);
	} finally {
		if (previous === undefined) delete process.env.GHOSTPAW_OUTPUT;
		else process.env.GHOSTPAW_OUTPUT = previous;
	}
});

test('plain import lists both field errors per item, with strict values and hints', async (t) => {
	const { run } = fixture(t);
	const input = JSON.stringify([
		{ claim: 'x', category: 'prediction', source: 'external' },
		{ claim: 'y' },
	]);
	const plain = await run('belief', 'import', input);
	assert.equal(plain.status, 2);
	assert.equal(plain.stdout, '');
	const categories = 'Valid categories: preference, fact, procedure, capability, custom.';
	const sources = 'Valid sources: explicit, observed, distilled, inferred.';
	assert.ok(
		plain.stderr.includes(
			`Item 0: Unsupported belief source: external. ${sources} Try inferred or, if seen first-hand, observed. Unsupported belief category: prediction. ${categories} Try custom.`,
		),
	);
	assert.ok(
		plain.stderr.includes(
			`Item 1: Missing belief source. ${sources} Missing belief category. ${categories}`,
		),
	);
	assert.doesNotMatch(plain.stderr, /undefined/);
	assert.equal((await run('show', '1')).status, 3);
	const help = (await run('belief', 'import', '--help')).stdout
		.split('\n')
		.filter((line) => /^ {2}(--)?input /.test(line));
	assert.equal(help.length, 2);
	const description = JSON.parse(
		(await run('describe', 'import_beliefs', '--json')).stdout,
	).description;
	for (const line of [...help, description])
		assert.ok(
			line.includes(`Each item requires claim, category and source. ${categories} ${sources}`),
		);
});
