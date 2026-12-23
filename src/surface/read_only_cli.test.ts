import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import {
	chmodSync,
	existsSync,
	mkdtempSync,
	readdirSync,
	readFileSync,
	rmSync,
	statSync,
	symlinkSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { Readable, Writable } from 'node:stream';
import { type TestContext, test } from 'node:test';
import { pathToFileURL } from 'node:url';
import { promisify } from 'node:util';
import { initLegacy060 } from '../beliefs/fixtures/legacy_060.ts';
import { createCodexMcpServer } from '../mcp.ts';
import { runToolCli } from '../surfaces/cli.ts';
import { codexCliOptions } from './codex_cli_options.ts';
import { codexOwnedMcpServer } from './codex_owned_mcp_server.ts';
import { openCodexDb } from './open_codex_db.ts';

function fixture(t: TestContext) {
	const dir = mkdtempSync(join(tmpdir(), 'codex-reader-'));
	t.after(() => {
		chmodSync(dir, 0o700);
		rmSync(dir, { recursive: true, force: true });
	});
	return { dir, path: join(dir, 'a #.db') };
}
async function invoke(path: string, ...args: string[]) {
	const chunks = { out: '', err: '' };
	const capture = (key: keyof typeof chunks) =>
		new Writable({
			write(chunk, _encoding, done) {
				chunks[key] += chunk;
				done();
			},
		});
	const code = await runToolCli(['--db', path, ...args], {
		...codexCliOptions,
		stdin: Readable.from([]),
		stdout: capture('out'),
		stderr: capture('err'),
	});
	return { ...chunks, code };
}
function snapshot(path: string) {
	const db = new DatabaseSync(`${pathToFileURL(path).href}?immutable=1`, { readOnly: true });
	try {
		return {
			bytes: readFileSync(path),
			mtime: statSync(path, { bigint: true }).mtimeNs,
			schema: db.prepare('SELECT * FROM sqlite_master ORDER BY name').all(),
			version: db.prepare('PRAGMA user_version').get(),
			files: readdirSync(join(path, '..')).sort(),
		};
	} finally {
		db.close();
	}
}
const add = [
	'belief',
	'add',
	'Deploy Tuesdays',
	'--source',
	'explicit',
	'--category',
	'fact',
	'--json',
];
function searchServer(path: string) {
	const server = createCodexMcpServer({ dbPath: path });
	return async () => {
		await server.handleMessage({ jsonrpc: '2.0', id: 1, method: 'initialize' });
		const response = await server.handleLine(
			JSON.stringify({
				jsonrpc: '2.0',
				id: 2,
				method: 'tools/call',
				params: { name: 'search_codex', arguments: { query: 'deploy' } },
			}),
		);
		return JSON.parse(response as string).result;
	};
}
test('CLI and MCP read a checkpointed WAL file without touching the database or creating sidecars', async (t) => {
	const { path, dir } = fixture(t);
	assert.equal((await invoke(path, ...add)).err, '');
	const before = snapshot(path);
	assert.deepEqual(before.files, ['a #.db']);
	if (process.platform !== 'win32') {
		chmodSync(path, 0o400);
		chmodSync(dir, 0o500);
	}
	for (const args of [
		['search', 'deploy'],
		['show', '1'],
		['get', '1', '1'],
		['belief', 'show', '1'],
		['review', 'list'],
		['review', 'status'],
		['alias', 'list'],
		['call', 'search_codex', '{"query":"deploy"}'],
		['inspect_codex_item', '--belief-id', '1'],
	]) {
		const result = await invoke(path, ...args, '--json');
		assert.equal(result.code, 0, result.err);
		assert.deepEqual(snapshot(path), before);
	}
	const result = await searchServer(path)();
	assert.equal(result.structuredContent.data.results[0].claim, 'Deploy Tuesdays');
	assert.deepEqual(snapshot(path), before);
});
test('missing CLI and MCP reads leave the parent directory absent; a live WAL is visible', async (t) => {
	const { dir } = fixture(t);
	const path = join(dir, 'nested', 'db');
	const search = searchServer(path);
	for (const args of [
		['search', 'deploy'],
		['call', 'review_codex', '{"view":"list"}'],
	]) {
		const result = await invoke(path, ...args);
		assert.equal(result.code, 3);
		assert.match(result.err, /Database not found: .*first write/);
	}
	assert.equal((await search()).isError, true);
	assert.equal((await invoke(path, 'migrate', '--help')).code, 0);
	assert.equal((await invoke(path, 'migrate', 'unexpected')).code, 2);
	assert.equal(existsSync(join(dir, 'nested')), false);
	assert.equal((await invoke(path, 'migrate')).err, '');
	const writer = new DatabaseSync(path);
	try {
		writer.exec("INSERT INTO query_aliases VALUES('x','y',1)");
		assert.equal(existsSync(`${path}-wal`), true);
		assert.match((await invoke(path, 'alias', 'list')).out, /x {2}y/);
		if (process.platform !== 'win32') {
			const link = join(dir, 'linked.db');
			symlinkSync(path, link);
			assert.match((await invoke(link, 'alias', 'list')).out, /x {2}y/);
		}
		assert.equal((await search()).isError, false);
	} finally {
		writer.close();
	}
});
test('legacy reads give a migrate hint; explicit and implicit upgrades report once', async (t) => {
	const { dir } = fixture(t);
	for (const command of [['migrate', '--json'], add]) {
		const path = join(dir, command[0] as string);
		const legacy = new DatabaseSync(path);
		initLegacy060(legacy);
		const beforeVersion = Number(legacy.prepare('PRAGMA schema_version').get()?.schema_version);
		legacy.close();
		const before = snapshot(path);
		const result = await invoke(path, 'search', 'deploy');
		assert.equal(result.code, 1);
		assert.match(result.err, /^.*run ghostpaw-codex migrate.*\n$/);
		assert.match(JSON.stringify(await searchServer(path)()), /ghostpaw-codex migrate/);
		assert.deepEqual(snapshot(path), before);
		const upgrade = await invoke(path, ...command);
		assert.equal(upgrade.code, 0, upgrade.err);
		const check = new DatabaseSync(path, { readOnly: true });
		const after = Number(check.prepare('PRAGMA schema_version').get()?.schema_version);
		check.close();
		assert.ok(after > beforeVersion);
		assert.equal(upgrade.err, `Codex database schema upgraded (${beforeVersion} -> ${after}).\n`);
		if (command[0] === 'migrate')
			assert.deepEqual(JSON.parse(upgrade.out), { ok: true, before: beforeVersion, after });
		const again = await invoke(path, 'migrate', '--json');
		assert.equal(again.err, '');
		assert.deepEqual(JSON.parse(again.out), { ok: true, before: after, after });
		assert.equal((await invoke(path, ...add)).err, '');
	}
});

test('a read-only snapshot rejects writes and remains consistent across a checkpoint', async (t) => {
	const { path } = fixture(t);
	assert.equal((await invoke(path, ...add)).code, 0);
	const snapshot = await openCodexDb(path, { readOnly: true });
	try {
		assert.throws(() => snapshot.exec("INSERT INTO query_aliases VALUES('a','b',1)"), /readonly/i);
		assert.equal((await invoke(path, 'alias', 'add', 'abc', 'xyz')).code, 0);
		assert.equal(snapshot.prepare('SELECT * FROM query_aliases').get(), undefined);
		assert.match((await invoke(path, 'alias', 'list')).out, /abc {2}xyz/);
	} finally {
		snapshot.close();
	}
});

test('owned MCP retains in-memory writes for later reads in the same session', async () => {
	const { server, close } = codexOwnedMcpServer({ dbPath: ':memory:' });
	try {
		await server.handleMessage({ jsonrpc: '2.0', id: 1, method: 'initialize' });
		const call = async (name: string, args: object) =>
			JSON.parse(
				(await server.handleLine(
					JSON.stringify({
						jsonrpc: '2.0',
						id: 2,
						method: 'tools/call',
						params: { name, arguments: args },
					}),
				)) as string,
			).result;
		assert.equal(
			(
				await call('remember_belief', {
					claim: 'Deploy Tuesdays',
					source: 'explicit',
					category: 'fact',
				})
			).isError,
			false,
		);
		assert.equal(
			(await call('search_codex', { query: 'deploy' })).structuredContent.data.results[0].claim,
			'Deploy Tuesdays',
		);
	} finally {
		close();
	}
});
test('reads preserve rollback journal mode and identify an incomplete search schema', async (t) => {
	const { path } = fixture(t);
	const db = await openCodexDb(path);
	db.exec('PRAGMA journal_mode=DELETE');
	db.close();
	const original = snapshot(path);
	assert.equal((await invoke(path, 'review', 'status')).code, 0);
	assert.deepEqual(snapshot(path), original);
	const writer = new DatabaseSync(path);
	writer.exec('DROP TABLE beliefs_fts');
	writer.close();
	const incomplete = snapshot(path);
	const result = await invoke(path, 'call', 'search_codex', '{"query":"deploy"}');
	assert.equal(result.code, 1);
	assert.match(result.err, /ghostpaw-codex migrate/);
	assert.deepEqual(snapshot(path), incomplete);
});

test('write opens identify read-only WAL sidecars, database and directory', async (t) => {
	const { dir, path } = fixture(t);
	const wal = `${path}-wal`,
		shm = `${path}-shm`;
	assert.equal((await invoke(path, 'migrate')).code, 0);
	const restore = () => {
		chmodSync(dir, 0o700);
		for (const file of [path, wal, shm]) if (existsSync(file)) chmodSync(file, 0o600);
	};
	try {
		for (const args of [
			['migrate', '--json'],
			add,
			[
				'call',
				'remember_belief',
				JSON.stringify({ claim: 'y', source: 'explicit', category: 'fact' }),
				'--json',
			],
		]) {
			// Leave real uncheckpointed WAL frames after the writer exits.
			await promisify(execFile)(process.execPath, [
				'--no-warnings',
				'-e',
				`const db=new (require('node:sqlite').DatabaseSync)(process.argv[1]); db.exec('PRAGMA user_version=1'); process.exit(0)`,
				path,
			]);
			assert.ok(statSync(wal).size > 0);
			for (const file of [path, wal, shm]) chmodSync(file, 0o400);
			chmodSync(path, 0o600);
			const result = await invoke(path, ...args);
			if (process.getuid?.() !== 0) {
				assert.equal(result.code, 1, result.err);
				const { error } = JSON.parse(result.out);
				assert.equal(error.code, 'read_only');
				assert.equal(result.err, `${error.message}\n`);
				for (const part of [wal, shm, 'read-only', 'chmod u+w'])
					assert.ok(result.err.includes(part), result.err);
			}
			restore();
		}
		assert.equal((await invoke(path, 'migrate')).code, 0);
		for (const [file, mode] of [
			[dir, 0o500],
			[path, 0o400],
		] as const) {
			chmodSync(file, mode);
			const result = await invoke(path, 'migrate');
			if (process.getuid?.() !== 0) {
				assert.equal(result.code, 1, result.err);
				assert.ok(result.err.startsWith(`Cannot write database: ${file} (read-only)`), result.err);
			}
			restore();
		}
	} finally {
		restore();
	}
});
