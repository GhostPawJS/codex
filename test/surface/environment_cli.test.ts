import assert from 'node:assert/strict';
import {
	chmodSync,
	closeSync,
	mkdirSync,
	mkdtempSync,
	openSync,
	readdirSync,
	renameSync,
	rmSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { test } from 'node:test';
import { initCodexTables } from '@ghostpaw/codex';
import { type CliOptions, clockIsFixed, runCli } from '../support/cli.ts';

// The program among other processes, folders, clocks and broken streams.

const fact = ['--source', 'explicit', '--category', 'fact'];

async function inFolder(run: (dir: string, add: Add) => Promise<void>) {
	const dir = mkdtempSync(join(tmpdir(), 'codex-environment-'));
	try {
		await run(dir, (claim, db = join(dir, 'test.db'), options = {}) =>
			runCli(['belief', 'add', claim, ...fact, '--db', db], options),
		);
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
}
type Add = (claim: string, db?: string, options?: CliOptions) => ReturnType<typeof runCli>;

test('processes that create the same new folders at once all succeed', async () => {
	await inFolder(async (dir, add) => {
		for (let round = 0; round < 3; round++) {
			const db = join(dir, `new${round}`, 'a', 'b', 'c', 'test.db');
			const results = await Promise.all(
				Array.from({ length: 10 }, (_, index) => add(`claim ${index}`, db)),
			);
			for (const result of results) assert.equal(result.code, 0, result.err);
			const listed = await runCli(['review', 'list', '--json', '--db', db]);
			assert.equal(JSON.parse(listed.out).data.payload.data.length, 10);
		}
	});
});

test('a read during the first write waits for the tables', async () => {
	await inFolder(async (dir, add) => {
		for (let round = 0; round < 4; round++) {
			const db = join(dir, `${round}.db`);
			const read = () => runCli(['search', 'tea', '--db', db]);
			const [write, ...reads] = await Promise.all([add('tea', db), read(), read(), read(), read()]);
			assert.equal(write.code, 0, write.err);
			for (const { code, err } of reads) assert.ok(code === 0 || /not found/.test(err), err);
		}
	});
});

test('a read waits for tables that take their time', async () => {
	await inFolder(async (dir) => {
		const path = join(dir, 'test.db');
		const db = new DatabaseSync(path);
		db.exec('PRAGMA journal_mode=WAL; BEGIN IMMEDIATE');
		initCodexTables(db);
		const read = runCli(['review', 'list', '--db', path]);
		await new Promise((resolve) => setTimeout(resolve, 1000));
		db.exec('COMMIT');
		const { code, err } = await read;
		db.close();
		assert.equal(code, 0, err);
	});
});

test('a read waits for a writer that was suspended before it made the index of its WAL', async () => {
	await inFolder(async (dir) => {
		const path = join(dir, 'test.db');
		const db = new DatabaseSync(path);
		db.exec('PRAGMA journal_mode=WAL');
		initCodexTables(db);
		renameSync(`${path}-shm`, `${path}-later`);
		const read = runCli(['review', 'list', '--db', path]);
		await new Promise((resolve) => setTimeout(resolve, 400));
		renameSync(`${path}-later`, `${path}-shm`);
		const { code, err } = await read;
		assert.equal(code, 0, err);

		renameSync(`${path}-shm`, `${path}-later`);
		const abandoned = await runCli(['review', 'list', '--db', path]);
		renameSync(`${path}-later`, `${path}-shm`);
		db.close();
		assert.notEqual(abandoned.code, 0);
		assert.match(abandoned.err, /WAL index is unavailable; open the database for writing/);
	});
});

const isRoot = process.getuid?.() === 0 && 'root may write everywhere';

test('a folder that cannot be made is explained', { skip: isRoot }, async () => {
	await inFolder(async (dir, add) => {
		const closed = join(dir, 'closed');
		mkdirSync(closed, { mode: 0o500 });
		const { code, err } = await add('tea', join(closed, 'new', 'test.db'));
		assert.equal(code, 2);
		assert.match(err, /Cannot create database directory .*: permission denied/);
	});
});

test('a path may lead back out of a folder that does not exist', async () => {
	await inFolder(async (dir, add) => {
		mkdirSync(join(dir, 'there'));
		const result = await add('tea', `${dir}/missing/../there/test.db`);
		assert.equal(result.code, 0, result.err);
		assert.deepEqual(readdirSync(join(dir, 'there')), ['test.db']);
	});
});

test('output that cannot be written is a failure', async () => {
	await inFolder(async (dir, add) => {
		assert.equal((await add('tea')).code, 0);
		const readOnly = openSync(join(dir, 'test.db'), 'r');
		try {
			const result = await runCli(['tools', '--json'], { stdout: readOnly });
			assert.equal(result.code, 1);
			assert.notEqual(result.err, '');
		} finally {
			closeSync(readOnly);
		}
	});
});

test('malformed input bytes are replaced one by one', async () => {
	await inFolder(async (dir) => {
		const bytes = [0x61, 0xed, 0xa0, 0x80, 0x62, 0xff, 0x63, 0xe2, 0x82, 0x64];
		const input = Buffer.concat([
			Buffer.from('{"source":"explicit","category":"fact","claim":"'),
			Buffer.from(bytes),
			Buffer.from('"}'),
		]);
		const db = join(dir, 'test.db');
		assert.equal((await runCli(['belief', 'add', '-', '--db', db], { input })).code, 0);
		const shown = JSON.parse((await runCli(['belief', 'show', '1', '--json', '--db', db])).out);
		assert.match(JSON.stringify(shown), /a\ufffd\ufffd\ufffdb\ufffdc\ufffdd/);
	});
});

test('a day that a time zone skipped is no date', { skip: clockIsFixed }, async () => {
	await inFolder(async (dir, add) => {
		const options = { env: { TZ: 'Pacific/Apia' }, now: Date.UTC(2011, 11, 1) };
		const db = join(dir, 'test.db');
		assert.equal((await add('tea', db, options)).code, 0);
		const defer = (day: string) =>
			runCli(['belief', 'defer', '1', '--deferred-until', day, '--db', db], options);
		const skipped = await defer('2011-12-30');
		assert.equal(skipped.code, 2);
		assert.match(skipped.err, /Invalid --deferred-until "2011-12-30"/);
		assert.equal((await defer('2011-12-29')).code, 0);
		assert.equal((await defer('2011-12-31')).code, 0);
		assert.equal((await defer('2011-12-31T24:00:00.0000000001Z')).code, 2);
	});
});

test('time zones are named alike in every build', { skip: clockIsFixed }, async () => {
	await inFolder(async (dir, add) => {
		const db = join(dir, 'test.db');
		const now = Date.UTC(2026, 0, 15, 12);
		assert.equal((await add('tea', db, { now })).code, 0);
		for (const [zone, name] of [
			['America/Denver', '05:00 MST'],
			['America/Hermosillo', '05:00 GMT-7'],
			['America/Whitehorse', '05:00 GMT-7'],
			['America/Adak', '02:00 HAST'],
			['Pacific/Honolulu', '02:00 HST'],
			['Asia/Kolkata', '17:30 GMT+5:30'],
			['Europe/Berlin', '13:00 GMT+1'],
			['UTC', '12:00 UTC'],
		] as const) {
			const env = { TZ: zone, LC_ALL: 'en_US.UTF-8', LANG: 'en_US.UTF-8' };
			const shown = await runCli(['belief', 'show', '1', '--db', db], { env });
			assert.ok(shown.out.includes(`2026-01-15 ${name}`), `${zone}: ${shown.out}`);
		}
	});
});

test('a write repairs a search index that lost its entries', async () => {
	await inFolder(async (dir, add) => {
		const path = join(dir, 'test.db');
		assert.equal((await add('black coffee')).code, 0);
		assert.equal((await add('green tea')).code, 0);
		const db = new DatabaseSync(path);
		db.exec("INSERT INTO beliefs_fts(beliefs_fts) VALUES('delete-all')");
		db.close();
		assert.equal((await runCli(['belief', 'retire', '1', '--db', path])).code, 0);
		assert.match((await runCli(['search', 'tea', '--db', path])).out, /green tea/);
	});
});

test(
	'a write to a file that forbids it is a system error',
	{
		skip: isRoot,
	},
	async () => {
		await inFolder(async (dir, add) => {
			assert.equal((await add('tea')).code, 0);
			const db = join(dir, 'test.db');
			chmodSync(db, 0o444);
			const retired = await runCli(['belief', 'retire', '1', '--json', '--db', db]);
			assert.equal(retired.code, 1, retired.err);
			assert.match(retired.out + retired.err, /system_error/);
			assert.match((await runCli(['search', 'tea', '--db', db])).out, /tea/);
		});
	},
);

test('a failed write leaves no trace of its connection', async () => {
	await inFolder(async (dir, add) => {
		assert.equal((await add('tea')).code, 0);
		const db = join(dir, 'test.db');
		assert.equal((await runCli(['belief', 'confirm', '99', '--db', db])).code, 3);
		assert.equal((await runCli(['belief', 'add', '', ...fact, '--db', db])).code !== 0, true);
		assert.deepEqual(readdirSync(dir), ['test.db']);
	});
});

test('the MCP server answers whatever arrives on its input', async () => {
	await inFolder(async (dir) => {
		const request = (id: number, method: string, params = {}) =>
			JSON.stringify({ jsonrpc: '2.0', id, method, params });
		const claim = 'Müller 🙂 trinkt Tee';
		const input = [
			'nope',
			'',
			`${request(1, 'initialize', { protocolVersion: '2025-06-18' })}\r`,
			'   ',
			JSON.stringify({ jsonrpc: '2.0', method: 'notifications/initialized' }),
			'[]',
			request(2, 'tools/call', { name: 'nothing' }),
			request(3, 'tools/call', {
				name: 'remember_belief',
				arguments: { claim, source: 'explicit', category: 'fact' },
			}),
			request(4, 'tools/call', { name: 'remember_belief', arguments: { claim: 5 } }),
			request(5, 'nothing'),
			request(6, 'tools/call', { name: 'search_codex', arguments: { query: 'tee' } }),
		].join('\n');
		const served = await runCli(['mcp', '--db', join(dir, 'test.db')], { input });
		assert.equal(served.code, 0, served.err);
		const replies = served.out
			.trimEnd()
			.split('\n')
			.map((line) => JSON.parse(line));
		assert.deepEqual(
			replies.map((reply) => [reply.id, reply.error?.code ?? reply.result.isError ?? 'ok']),
			[
				[null, -32700],
				[1, 'ok'],
				[null, -32600],
				[2, -32602],
				[3, false],
				[4, true],
				[5, -32601],
				[6, false],
			],
		);
		assert.ok(served.out.includes(claim));
	});
});

test('the MCP server reports a database that it cannot open and goes on', async () => {
	await inFolder(async (dir) => {
		const lines = [1, 2].map((id) =>
			JSON.stringify({
				jsonrpc: '2.0',
				id,
				method: id === 1 ? 'initialize' : 'tools/call',
				params: { name: 'search_codex', arguments: { query: 'tea' } },
			}),
		);
		const again = lines[1]?.replace('"id":2', '"id":3');
		const served = await runCli(['mcp', '--db', dir], { input: [...lines, again].join('\n') });
		const replies = served.out
			.trimEnd()
			.split('\n')
			.map((line) => JSON.parse(line));
		assert.deepEqual(
			replies.map((reply) => reply.id),
			[1, 2, 3],
		);
		assert.equal(replies[1].result.isError, true);
	});
});
