import assert from 'node:assert/strict';
import { mkdtempSync, rmSync, statSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { Readable, Writable } from 'node:stream';
import { test } from 'node:test';
import { runToolCli } from '../surfaces/cli.ts';
import { codexCliOptions } from './codex_cli_options.ts';

test('codex noun verb add, search, show and not found use a file database', async () => {
	const dir = mkdtempSync(join(tmpdir(), 'codex-cli-'));
	try {
		const invoke = async (args: string[]) => {
			let out = '';
			const code = await runToolCli(
				[...args, '--db', join(dir, 'parents', 'nested', 'test.db'), '--json'],
				{
					...codexCliOptions,
					stdin: Readable.from([]),
					stdout: new Writable({
						write(chunk, _encoding, cb) {
							out += String(chunk);
							cb();
						},
					}),
					stderr: new Writable({
						write(_chunk, _encoding, cb) {
							cb();
						},
					}),
				},
			);
			return { code, result: JSON.parse(out) };
		};
		const added = await invoke([
			'belief',
			'add',
			'Deploys happen on Tuesdays',
			'--source',
			'explicit',
			'--category',
			'procedure',
		]);
		assert.equal(added.code, 0);
		if (process.platform !== 'win32') {
			assert.equal(statSync(join(dir, 'parents')).mode & 0o777, 0o700);
			assert.equal(statSync(join(dir, 'parents', 'nested')).mode & 0o777, 0o700);
			assert.equal(statSync(join(dir, 'parents', 'nested', 'test.db')).mode & 0o777, 0o600);
		}
		const found = await invoke(['search', 'deploys']);
		assert.equal(found.result.data.results[0].id, added.result.data.belief.id);
		assert.equal((await invoke(['belief', 'show', String(added.result.data.belief.id)])).code, 0);
		assert.equal((await invoke(['belief', 'show', '99999'])).code, 3);
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});

test('plain CLI output, quiet ids, per-action help, dates and guide commands', async () => {
	const dir = mkdtempSync(join(tmpdir(), 'codex-plain-'));
	const path = join(dir, 'test.db');
	const invoke = async (args: string[]) => {
		let out = '',
			err = '';
		const stream = (append: (text: string) => void) =>
			new Writable({
				write(chunk, _encoding, cb) {
					append(String(chunk));
					cb();
				},
			});
		const code = await runToolCli([...args, '--db', path], {
			...codexCliOptions,
			stdin: Readable.from([]),
			stdout: stream((text) => {
				out += text;
			}),
			stderr: stream((text) => {
				err += text;
			}),
		});
		return { code, out, err };
	};
	try {
		const add = await invoke([
			'belief',
			'add',
			'Deploys\ngo out on Tuesdays.',
			'--source',
			'explicit',
			'--category',
			'procedure',
		]);
		assert.equal(add.code, 0);
		assert.match(add.out, /id: +1\nclaim: +Deploys go out on Tuesdays\./);
		assert.match(add.out, /certainty: +0\.90/);
		assert.match(add.out, /created: +\d{4}-\d{2}-\d{2} \d{2}:\d{2}/);
		assert.match(
			(await invoke(['search', 'deploys'])).out,
			/^1 {2}Deploys go out on Tuesdays\. {2}\[0\.90 explicit strong\]\n$/,
		);
		assert.equal((await invoke(['search', 'deploys', '--quiet'])).out, '1\n');
		assert.equal((await invoke(['review', 'log', '--quiet'])).out, '1\n');
		assert.equal((await invoke(['review', 'status', '--quiet'])).out, '');
		for (const now of ['-3d', '30d', '+3d'])
			assert.equal((await invoke(['review', 'status', '--now', now])).code, 0);
		const badNow = await invoke(['review', 'status', '--now', 'not-a-date']);
		assert.equal(badNow.code, 2);
		assert.match(badNow.err, /Invalid --now "not-a-date"/);
		assert.equal((await invoke(['version', '--quiet'])).out, '');
		assert.match((await invoke(['review', 'status'])).out, /activeBeliefCount: +1/);
		assert.match(
			(await invoke(['review', 'log'])).out,
			/^1 {2}remembered {2}Deploys go out on Tuesdays\./,
		);
		assert.match((await invoke(['belief', 'show', '1'])).out, /lineage: +1/);
		assert.match((await invoke(['review', 'flags'])).out, /0 beliefs flagged/);
		assert.match(
			(await invoke(['belief', 'defer', '1', '--deferred-until', '+3d'])).out,
			/\(id 1\)/,
		);
		assert.match((await invoke(['belief', 'show', '1'])).out, /deferred until:/);
		assert.equal(
			(await invoke(['belief', 'defer', '1', '--deferred-until', '2000-01-01'])).code,
			2,
		);
		const clarify = await invoke(['belief', 'correct', '1']);
		assert.equal(clarify.code, 2);
		assert.equal(clarify.out, '');
		assert.match(clarify.err, /Missing: --claim/);
		const missing = await invoke(['search']);
		assert.equal(missing.code, 2);
		assert.match(
			missing.err,
			/Missing required argument: query\. Usage: ghostpaw-codex search <query> \[flags\]. See ghostpaw-codex search --help/,
		);
		for (const action of ['confirm', 'correct', 'forget', 'defer', 'merge']) {
			const help = await invoke(['belief', action, '--help']);
			assert.equal(help.code, 0);
			assert.equal(help.out.includes('--deferred-until'), action === 'defer');
			assert.equal(help.out.includes('--claim'), ['correct', 'merge'].includes(action));
			const invalid = await invoke(['belief', action, '--unknown', 'unused']);
			assert.equal(invalid.code, 2);
			assert.match(invalid.err, /Allowed flags:/);
		}
		assert.match((await invoke(['--help'])).out, new RegExp(`Database: ${path}`));
		assert.match((await invoke(['--version'])).out, /^ghostpaw-codex \d+\.\d+\.\d+ \(library\)/);
		assert.match((await invoke(['skill', '--help'])).out, /Usage: ghostpaw-codex skill/);
		assert.match((await invoke(['skill', '--list'])).out, /capture-beliefs-well {2}/);
		assert.equal((await invoke(['skill', 'capture-beliefs-wel'])).code, 2);
		assert.ok(
			JSON.parse((await invoke(['search', 'deploys', '--json', '--compact'])).out).data.results
				.length,
		);
		assert.ok(
			JSON.parse((await invoke(['call', 'search_codex', '{"query":"deploys"}'])).out).data.results
				.length,
		);
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});

test('alias commands support text, JSON, quiet, help and usage errors', async () => {
	const dir = mkdtempSync(join(tmpdir(), 'codex-alias-'));
	const invoke = async (args: string[]) => {
		let out = '',
			err = '';
		const stream = (append: (value: string) => void) =>
			new Writable({
				write(chunk, _encoding, cb) {
					append(String(chunk));
					cb();
				},
			});
		const code = await runToolCli([...args, '--db', join(dir, 'test.db')], {
			...codexCliOptions,
			stdin: Readable.from([]),
			stdout: stream((s) => {
				out += s;
			}),
			stderr: stream((s) => {
				err += s;
			}),
		});
		return { code, out, err };
	};
	try {
		assert.equal((await invoke(['migrate'])).code, 0);
		assert.equal((await invoke(['alias', 'list'])).out, 'No aliases.\n');
		assert.equal(
			(await invoke(['alias', 'add', 'Class', 'Warrior'])).out,
			'Added alias: class -> warrior\n',
		);
		assert.equal((await invoke(['alias', 'list'])).out, 'class  warrior\n');
		const listed = await invoke(['alias', 'list', '--json']);
		assert.equal(JSON.parse(listed.out).data[0].term, 'class');
		assert.equal(typeof JSON.parse(listed.out).data[0].createdAt, 'number');
		assert.equal(
			JSON.parse((await invoke(['alias', 'add', 'class', 'warrior', '--json'])).out).ok,
			true,
		);
		assert.equal((await invoke(['alias', 'list', '--quiet'])).out, 'class warrior\n');
		assert.equal(
			(await invoke(['alias', 'remove', 'class', 'warrior'])).out,
			'Removed alias: class -> warrior\n',
		);
		assert.equal(
			JSON.parse((await invoke(['alias', 'remove', 'class', 'warrior', '--json'])).out).ok,
			false,
		);
		const missing = await invoke(['alias', 'remove', 'class', 'warrior']);
		assert.equal(missing.code, 3);
		assert.match(missing.err, /alias list/);
		for (const args of [
			[],
			['add'],
			['add', 'class'],
			['remove'],
			['remove', 'class'],
			['list', 'extra'],
		])
			assert.equal((await invoke(['alias', ...args])).code, 2);
		assert.match((await invoke(['alias', '--help'])).out, /alias add <term> <alias>/);
		assert.match((await invoke(['--help'])).out, /alias/);
		for (const shell of ['bash', 'zsh', 'fish'])
			assert.match((await invoke(['completions', shell])).out, /alias/);
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});
