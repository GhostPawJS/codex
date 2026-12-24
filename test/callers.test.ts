import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { test } from 'node:test';
import { setFlagsFromString } from 'node:v8';
import { runInNewContext } from 'node:vm';
import * as codex from '../dist/index.js';
import { createMcpServer } from '../dist/mcp.js';

// What JavaScript callers do beyond the types and the usual order of calls.

const { read, write, initCodexTables } = codex;
const fact = { source: 'explicit', category: 'fact' } as const;
// biome-ignore lint/suspicious/noExplicitAny: these calls are wrong on purpose
const wrong = (value: unknown) => value as any;

function memory(...claims: string[]) {
	const db = new DatabaseSync(':memory:');
	initCodexTables(db);
	for (const claim of claims) write.remember(db, { claim, ...fact });
	return db;
}

for (const [change, sql] of [
	[
		'added',
		"INSERT INTO beliefs (claim, claim_normalized, certainty, evidence, source, category, created_at, verified_at, embedding, embedding_norm, embedding_dim, embedding_version) SELECT 'gamma fact', 'gamma fact', certainty, evidence, source, category, created_at, verified_at, embedding, embedding_norm, embedding_dim, embedding_version FROM beliefs WHERE id = 1",
	],
	['deleted', 'DELETE FROM beliefs WHERE id = 2'],
	['superseded', "UPDATE beliefs SET superseded_by = 1, superseded_reason = 'merged' WHERE id = 2"],
] as const)
	test(`a connection that is reopened notices a belief ${change} meanwhile`, () => {
		const dir = mkdtempSync(join(tmpdir(), 'codex-reopen-'));
		const path = join(dir, 'test.db');
		const db = new DatabaseSync(path);
		try {
			initCodexTables(db);
			write.remember(db, { claim: 'alpha fact', ...fact });
			write.remember(db, { claim: 'beta fact', ...fact });
			db.close();
			db.open();
			// Two duplicates without a change fill everything that is kept in memory.
			read.listBeliefProximity(db, 1);
			write.remember(db, { claim: 'beta fact', ...fact });
			write.remember(db, { claim: 'beta fact', ...fact });
			db.close();
			const other = new DatabaseSync(path);
			other.exec(sql);
			other.close();
			db.open();
			const { claims, active } = {
				claims: ['beta fact', 'gamma fact'],
				active: () =>
					(
						db
							.prepare('SELECT claim FROM beliefs WHERE superseded_by IS NULL ORDER BY claim')
							.all() as { claim: string }[]
					).map((row) => row.claim),
			};
			for (const claim of claims) {
				const result = write.remember(db, { claim, ...fact });
				assert.equal(result.isActive, true);
				assert.equal(result.claim, claim);
			}
			assert.deepEqual(active(), ['alpha fact', 'beta fact', 'gamma fact']);
		} finally {
			db.close();
			rmSync(dir, { recursive: true, force: true });
		}
	});

test('the memory of a connection follows every kind of write by itself and others', () => {
	const dir = mkdtempSync(join(tmpdir(), 'codex-mixed-'));
	const path = join(dir, 'test.db');
	const db = new DatabaseSync(path);
	const other = new DatabaseSync(path);
	try {
		initCodexTables(db);
		let seed = 7;
		const pick = (count: number) => {
			seed = (seed * 48271) % 2147483647;
			return seed % count;
		};
		const claim = () => `claim ${pick(12)} about ${['tea', 'coffee', 'deploys'][pick(3)]}`;
		for (let step = 0; step < 400; step++) {
			const ids = (
				db.prepare('SELECT id FROM beliefs WHERE superseded_by IS NULL').all() as { id: number }[]
			).map((row) => row.id);
			const id = ids[pick(ids.length || 1)] ?? 0;
			const on = pick(5) === 0 ? other : db;
			const kind = ids.length < 3 ? 0 : pick(8);
			if (kind <= 1)
				write.remember(on, { claim: claim(), ...fact }, { skipProximity: pick(2) === 0 });
			else if (kind === 2) write.correctBelief(on, id, { claim: claim() });
			else if (kind === 3) write.forgetBelief(on, id);
			else if (kind === 4) write.deleteBelief(on, id);
			else if (kind === 5) write.mergeBeliefs(on, { beliefIds: ids.slice(0, 2) });
			else {
				on.exec('BEGIN');
				on.prepare('UPDATE beliefs SET superseded_by = id WHERE id = ?').run(id);
				read.listBeliefProximity(on, ids.find((one) => one !== id) ?? 0);
				on.exec(kind === 6 ? 'COMMIT' : 'ROLLBACK');
			}

			// A connection that has seen nothing yet must agree.
			const fresh = new DatabaseSync(path);
			const now = 1_800_000_000_000;
			const first = db
				.prepare('SELECT min(id) AS id FROM beliefs WHERE superseded_by IS NULL')
				.get();
			const known = (first as { id: number | null }).id;
			if (known !== null)
				assert.deepEqual(
					read.listBeliefProximity(db, known, 50, 0.3, now),
					read.listBeliefProximity(fresh, known, 50, 0.3, now),
				);
			fresh.close();
		}
	} finally {
		db.close();
		other.close();
		rmSync(dir, { recursive: true, force: true });
	}
});

test('limits of any size behave like those of Array.slice', () => {
	const claims = Array.from({ length: 8 }, (_, index) => `server fact ${index}`);
	const db = memory(...claims);
	const threshold = 0.1;
	for (const limit of [
		Number.POSITIVE_INFINITY,
		Number.MAX_SAFE_INTEGER,
		2 ** 32,
		2 ** 31,
		3,
		0,
		-1.5,
		-2,
		-(2 ** 40),
		Number.NaN,
	]) {
		const near = Array.from({ length: 7 }).slice(0, limit).length;
		assert.equal(read.listBeliefProximity(db, 1, limit, threshold).length, near, `${limit}`);
		const hits = Array.from({ length: 8 }).slice(0, limit).length;
		assert.equal(read.recall(db, 'fact 1 server', { limit }).length <= hits, true, `${limit}`);
	}
	const all = read.recall(db, 'server', { limit: 100 }).length;
	assert.ok(all > 1);
	for (const limit of [Number.POSITIVE_INFINITY, Number.MAX_SAFE_INTEGER, 2 ** 32])
		assert.equal(read.recall(db, 'server', { limit }).length, all);
	assert.equal(read.listBeliefProximity(db, 1, 9, Number.NaN).length, 7);
});

test('a filter by a name that does not exist finds nothing', () => {
	const db = memory('black coffee');
	assert.deepEqual(read.recall(db, 'coffee', { category: wrong('opinion') }), []);
	assert.deepEqual(read.recall(db, 'coffee', { source: wrong('rumour') }), []);
	assert.throws(() => read.recall(db, '"', { fts: true, category: wrong('opinion') }), {
		name: 'CodexValidationError',
	});
	assert.equal(read.recall(db, 'coffee', { category: wrong('') }).length, 1);
});

test('null never turns a mistake into a write', () => {
	const db = memory('black coffee', 'green tea', 'cold water');
	assert.throws(() => write.forgetBelief(db, 1, wrong({ successorId: null })), {
		message: 'Active belief null was not found.',
	});
	assert.throws(() => write.mergeBeliefs(db, wrong({ beliefIds: [1, 2], successorId: null })), {
		message: 'Active belief null was not found.',
	});
	assert.equal(read.listBeliefs(db).length, 3);
	assert.deepEqual(read.listBeliefs(db, wrong({ topic: null })), []);
	write.remember(db, { claim: 'coffee beans', topic: 'kitchen', ...fact });
	assert.deepEqual(
		read.recall(db, 'coffee', wrong({ topic: null })).map((hit) => hit.claim),
		['black coffee'],
	);
});

test('merging accepts any iterable of ids', () => {
	const db = memory('black coffee', 'green tea');
	assert.equal(
		write.mergeBeliefs(db, wrong({ beliefIds: new Set([1, 2]) })).claim,
		'black coffee / green tea',
	);
});

test('initCodexTables repairs a search index that lost its entries', () => {
	const db = memory('black coffee');
	db.exec("INSERT INTO beliefs_fts(beliefs_fts) VALUES('delete-all')");
	initCodexTables(db);
	const { n } = db
		.prepare("SELECT count(*) AS n FROM beliefs_fts WHERE beliefs_fts MATCH 'coffee'")
		.get() as { n: number };
	assert.equal(n, 1);
});

test('ids and evidence are not limited to 32 bits', () => {
	const db = memory('same claim');
	const large = 5_000_000_000;
	db.exec(`UPDATE beliefs SET evidence = ${2 ** 40}, id = ${large}`);
	assert.equal(write.confirmBelief(db, large).evidence, 2 ** 40 + 1);
	const second = write.remember(db, { claim: 'other claim', ...fact }).id;
	assert.equal(second, large + 1);
	assert.equal(write.mergeBeliefs(db, { beliefIds: [large, second] }).evidence, 2 ** 40 + 2);
});

test('errors and tool definitions keep the order of their fields', () => {
	const error = new codex.CodexNotFoundError('gone');
	assert.equal(JSON.stringify(error), '{"code":"not_found","name":"CodexNotFoundError"}');
	for (const tool of codex.tools.listCodexToolDefinitions())
		assert.deepEqual(Object.keys(tool), [
			'name',
			'description',
			'whenToUse',
			'whenNotToUse',
			'sideEffects',
			'readOnly',
			'inputSchema',
			'handler',
			'supportsClarification',
			'targetKinds',
			'inputDescriptions',
			'outputDescription',
		]);
});

test('an MCP server sees tools added later and asks for annotations when they are listed', async () => {
	let asked = 0;
	const define = (name: string, handler: () => unknown) => ({
		name,
		description: name,
		readOnly: true,
		inputSchema: { type: 'object', properties: {}, required: [], description: name },
		handler,
	});
	const tools = [define('early', () => ({ ok: true }))];
	const server = createMcpServer(
		wrong({
			name: 'test',
			version: '1',
			tools,
			context: () => undefined,
			annotations: () => {
				asked++;
				return undefined;
			},
		}),
	);
	const call = async (id: number, method: string, params = {}) =>
		// biome-ignore lint/suspicious/noExplicitAny: replies are inspected freely
		((await server.handleMessage({ jsonrpc: '2.0', id, method, params })) as any).result;
	await call(1, 'initialize');
	tools.push(define('late', () => () => 1));
	assert.equal(asked, 0);
	assert.deepEqual(
		(await call(2, 'tools/list')).tools.map((tool: { name: string }) => tool.name),
		['early', 'late'],
	);
	assert.equal(asked, 2);
	// A function has no JSON form.
	assert.deepEqual((await call(3, 'tools/call', { name: 'late' })).content, [
		{ type: 'text', text: 'null' },
	]);
	assert.equal(asked, 2);
});

test('a write that is committed succeeds although the file is locked right after', () => {
	const dir = mkdtempSync(join(tmpdir(), 'codex-locked-'));
	const db = new DatabaseSync(join(dir, 'test.db'));
	const other = new DatabaseSync(join(dir, 'test.db'));
	try {
		initCodexTables(db);
		for (const claim of ['tea is hot', 'tea is very hot', 'coffee is black'])
			write.remember(db, { claim, ...fact });
		// From here on, vectors are kept in memory.
		assert.equal(read.listBeliefProximity(db, 1, 5, 0.1).length > 0, true);
		const exec = db.exec.bind(db);
		db.exec = (sql) => {
			exec(sql);
			if (sql === 'COMMIT') other.exec('BEGIN EXCLUSIVE');
		};
		for (const change of [
			() => write.confirmBelief(db, 1).evidence,
			() => write.dismissProximityPair(db, 1, 3).dismissCount,
			() => write.mergeBeliefs(db, { beliefIds: [1, 2] }).id,
			() => write.forgetBelief(db, 3).id,
		]) {
			assert.equal(typeof change(), 'number');
			other.exec('ROLLBACK');
		}
		db.exec = exec;
		assert.equal(read.listBeliefs(db).length, 1);
		assert.deepEqual(read.listBeliefProximity(db, 4, 5, 0), []);
	} finally {
		db.close();
		other.close();
		rmSync(dir, { recursive: true, force: true });
	}
});

test('a detail finds the earlier claim whatever type the id has', () => {
	const db = memory('tea is hot');
	write.correctBelief(db, 1, { claim: 'tea is cold' });
	for (const id of [2, '2', 2n])
		assert.equal(read.getBeliefDetail(db, wrong(id))?.versionDiff?.before, 'tea is hot');
	db.close();
});

test('loose input is refused or stored as SQLite would', () => {
	const db = memory('tea is hot', 'coffee is black');
	assert.throws(() => write.mergeBeliefs(db, wrong({})), codex.isCodexError);
	const belief = write.remember(db, { claim: 'water is wet', ...fact, provenance: wrong(5) });
	assert.equal(belief.provenance, '5.0');
	assert.equal(read.getBeliefDetail(db, belief.id)?.provenance, '5.0');
	db.close();
});

// The database of the browser demo: SQLite 3.33, older than what Node ships.
test('an older SQLite answers like the one in Node', async () => {
	const load = createRequire(import.meta.url)('sql.js-fts5/dist/sql-asm.js');
	const old = new (await load()).Database();
	const query = (sql: string, values: unknown[]) => {
		// Node binds numbered parameters by position only since 24.7.
		assert.doesNotMatch(sql, /\?\d/);
		const statement = old.prepare(sql);
		const rows: unknown[] = [];
		if (values.length > 0) statement.bind(values);
		while (statement.step()) rows.push(statement.getAsObject());
		statement.free();
		return rows;
	};
	const olddb = wrong({
		exec: (sql: string) => void old.run(sql),
		close: () => old.close(),
		prepare: (sql: string) => ({
			all: (...values: unknown[]) => query(sql, values),
			get: (...values: unknown[]) => query(sql, values)[0],
			run: (...values: unknown[]) => {
				query(sql, values);
				const [lastInsertRowid, changes] = old.exec('SELECT last_insert_rowid(), changes()')[0]
					.values[0];
				return { lastInsertRowid, changes };
			},
		}),
	});
	const now = 1_800_000_000_000;
	const session = (db: DatabaseSync) => {
		initCodexTables(db);
		for (const claim of ['tea is hot', 'tea is very hot', 'coffee is black', 'water is wet'])
			write.remember(db, { claim, ...fact, provenance: 'me' }, { now });
		return [
			write.correctBelief(db, 1, { claim: 'tea is cold' }, { now }),
			write.mergeBeliefs(db, { beliefIds: [2, 5] }, { now }),
			write.dismissProximityPair(db, 3, 4, { now }),
			write.importBeliefs(db, [{ claim: 'milk is white', ...fact }, wrong({ claim: '' })]),
			read.recall(db, 'tea', { now }),
			read.getBeliefLineage(db, 1, now),
			read.getBeliefDetail(db, 2, now),
			read.listFlags(db, now + 9e10),
			write.deleteBelief(db, 1),
			read.listBeliefs(db, { now }).map((belief) => belief.id),
		];
	};
	const current = new DatabaseSync(':memory:');
	assert.equal(JSON.stringify(session(olddb)), JSON.stringify(session(current)));
	current.close();
	olddb.close();
});

test('an import stops at a full database and leaves nothing behind', () => {
	const db = memory('tea is hot');
	const { page_count } = wrong(db.prepare('PRAGMA page_count').get());
	db.exec(`PRAGMA max_page_count = ${page_count + 5}`);
	const items = Array.from({ length: 500 }, (_, i) => ({ claim: `claim number ${i}`, ...fact }));
	assert.throws(() => write.importBeliefs(db, items), /full/);
	assert.equal(db.isTransaction, false);
	assert.equal(read.listBeliefs(db).length, 1);
	db.close();
});

test('a dismissal may be part of a transaction of the caller', () => {
	const db = memory('tea is hot', 'tea is very hot');
	const count = () => db.prepare('SELECT dismiss_count AS n FROM dismissals').get()?.n;
	db.exec('BEGIN');
	assert.equal(write.dismissProximityPair(db, 1, 2).dismissCount, 1);
	assert.equal(write.dismissProximityPair(db, 2, 1).dismissCount, 2);
	db.exec('COMMIT');
	assert.equal(count(), 2);
	db.exec('BEGIN');
	write.dismissProximityPair(db, 1, 2);
	db.exec('ROLLBACK');
	assert.equal(count(), 2);
	assert.deepEqual(read.listBeliefProximity(db, 1, 5, 0), []);
	db.close();
});

test('errors of the database reach the caller as they are', () => {
	const dir = mkdtempSync(join(tmpdir(), 'codex-errors-'));
	const path = join(dir, 'test.db');
	const db = new DatabaseSync(path, { timeout: 0 });
	const other = new DatabaseSync(path);
	const changes = [
		() => write.remember(db, { claim: 'water is wet', ...fact }),
		() => write.confirmBelief(db, 1),
		() => write.correctBelief(db, 1, { claim: 'tea is cold' }),
		() => write.deferBelief(db, 1, Date.now() + 1e9),
		() => write.forgetBelief(db, 1),
		() => write.mergeBeliefs(db, { beliefIds: [1, 2] }),
		() => write.deleteBelief(db, 1),
		() => write.importBeliefs(db, [{ claim: 'milk is white', ...fact }]),
		() => write.dismissProximityPair(db, 1, 2),
		() => write.addQueryAlias(db, 'java', 'coffee'),
		() => write.removeQueryAlias(db, 'java', 'coffee'),
	];
	const reads = [
		() => read.recall(db, 'tea'),
		() => read.listBeliefs(db),
		() => read.listFlags(db),
		() => read.getBeliefDetail(db, 1),
		() => read.listBeliefProximity(db, 1),
	];
	try {
		initCodexTables(db);
		for (const claim of ['tea is hot', 'tea is very hot']) write.remember(db, { claim, ...fact });
		other.exec('BEGIN IMMEDIATE');
		for (const change of changes)
			assert.throws(change, { name: 'Error', message: 'database is locked', errcode: 5 });
		other.exec('ROLLBACK');
		db.close();
		for (const call of [...changes, ...reads])
			assert.throws(call, { name: 'Error', message: 'database is not open' });
	} finally {
		if (db.isOpen) db.close();
		other.close();
		rmSync(dir, { recursive: true, force: true });
	}
});

test('a damaged search index is an error, not an empty result', () => {
	const db = memory('tea is hot', 'coffee is black');
	db.enableDefensive(false);
	db.exec("UPDATE beliefs_fts_data SET block = x'0011' WHERE id > 10");
	assert.throws(() => read.recall(db, 'tea'), /corruption/);
	db.close();
});

test('a query_only connection remembers beliefs, and notices every change and reopening', () => {
	const dir = mkdtempSync(join(tmpdir(), 'codex-query-only-'));
	const path = join(dir, 'test.db');
	const writer = new DatabaseSync(path);
	const db = new DatabaseSync(path);
	try {
		initCodexTables(writer);
		for (const claim of ['alpha tea fact', 'alpha tea fact again'])
			write.remember(writer, { claim, ...fact });
		db.exec('PRAGMA query_only=ON');
		const near = () => read.listBeliefProximity(db, 1, 50, 0.3).map(({ id }) => id);
		let loads = 0;
		const prepare = db.prepare.bind(db);
		db.prepare = (sql: string) => {
			const statement = prepare(sql);
			if (sql.includes('group_concat(embedding')) {
				const get = statement.get.bind(statement);
				statement.get = (...values: never[]) => {
					loads++;
					return get(...values);
				};
			}
			return statement;
		};
		// The first search keeps the beliefs, the others read nothing.
		for (let search = 0; search < 4; search++) assert.deepEqual(near(), [2]);
		assert.equal(loads, 1);
		write.remember(writer, { claim: 'alpha tea fact once more', ...fact });
		assert.deepEqual(near().sort(), [2, 3]);
		db.close();
		write.deleteBelief(writer, 2);
		db.open();
		db.exec('PRAGMA query_only=ON');
		assert.deepEqual(near(), [3]);
	} finally {
		db.close();
		writer.close();
		rmSync(dir, { recursive: true, force: true });
	}
});

test('a database of 0.8.0 gets the index for foreign entities, and is searched alike without it', () => {
	const db = memory('Müller: likes tea', 'Ünal: prefers nal', 'Mira: likes tea', 'plain tea');
	const found = () => ['müller tea', 'nal', 'ünal', 'mira'].map((query) => read.recall(db, query));
	const names = () =>
		db.prepare("SELECT name FROM sqlite_master WHERE name = 'beliefs_foreign_idx'").all().length;
	const ids = () => found().map((hits) => hits.map((hit) => hit.id));
	const before = ids();
	assert.ok(before[0]?.includes(1) && before[1]?.includes(2), JSON.stringify(before));
	db.exec('DROP INDEX beliefs_foreign_idx');
	assert.deepEqual(ids(), before);
	initCodexTables(db);
	assert.equal(names(), 1);
	assert.deepEqual(ids(), before);
});

test(
	'a connection whose whole content is replaced forgets what it knew',
	{ skip: !('deserialize' in DatabaseSync.prototype) && 'needs a newer Node' },
	() => {
		for (const setup of ['', 'PRAGMA query_only=ON']) {
			const db = memory('alpha tea', 'alpha tea two', 'beta coffee') as ReturnType<
				typeof memory
			> & {
				serialize(): Uint8Array;
				deserialize(image: Uint8Array): void;
			};
			const other = memory('gamma one', 'delta coffee', 'alpha tea') as typeof db;
			// Two duplicates fill everything that is kept in memory.
			for (let i = 0; i < 2; i++) write.remember(db, { claim: 'alpha tea', ...fact });
			db.exec(setup || 'SELECT 1');
			read.listBeliefProximity(db, 1);
			db.deserialize(other.serialize());
			assert.deepEqual(
				read.listBeliefProximity(db, 1, 50, 0.1, 1_800_000_000_000),
				read.listBeliefProximity(other, 1, 50, 0.1, 1_800_000_000_000),
			);
			db.exec('PRAGMA query_only=OFF');
			assert.equal(write.remember(db, { claim: 'alpha tea', ...fact }).id, 3);
			assert.equal(write.remember(db, { claim: 'alpha tea two', ...fact }).id, 4);
			db.close();
			other.close();
		}
	},
);

test('trends and flags are the same whether few or most beliefs are superseded', () => {
	const db = memory(...Array.from({ length: 40 }, (_, index) => `belief number ${index}`));
	const naive = () =>
		(
			db
				.prepare(
					"SELECT count(*) AS n FROM beliefs WHERE superseded_by IS NOT NULL AND certainty >= 0.8 AND superseded_reason = 'corrected'",
				)
				.get() as { n: number }
		).n;
	for (let superseded = 1; superseded < 40; superseded++) {
		db.prepare(
			"UPDATE beliefs SET superseded_by = 40, superseded_reason = 'corrected', certainty = 0.9 WHERE id = ?",
		).run(superseded);
		assert.equal(read.getTrends(db).revisedHighCertaintyCount, naive());
		const last = read.listFlags(db, 1_900_000_000_000).find((flag) => flag.id === 40);
		assert.equal(last?.reasonCodes.includes('unstable'), superseded >= 2);
	}
	db.close();
});

for (const encoding of ['UTF-8', 'UTF-16le'])
	test(`vectors read in blocks compare like single ones (${encoding})`, () => {
		const db = new DatabaseSync(':memory:');
		db.exec(`PRAGMA encoding = '${encoding}'`);
		initCodexTables(db);
		const topics = ['tea', 'solar', 'deploys', 'gardens', 'Übung'];
		write.importBeliefs(
			db,
			Array.from({ length: 4200 }, (_, i) => ({
				claim: `Note ${i} on ${topics[i % 5]} and ${topics[(i * 7) % 3]} number ${i % 90}`,
				...fact,
			})),
		);
		const near = () =>
			read
				.listBeliefProximity(db, 1500, 5000, 0.4)
				.map(({ id, similarity }) => [id, similarity] as const)
				.sort(([a], [b]) => a - b);
		const vectorOf = (blob: Uint8Array | null) =>
			blob?.byteLength === 1024 ? new Float32Array(blob.slice().buffer) : undefined;
		const one = () => {
			const rows = db
				.prepare('SELECT id, embedding FROM beliefs WHERE superseded_by IS NULL ORDER BY id')
				.all() as { id: number; embedding: Uint8Array | null }[];
			const origin = vectorOf(rows.find(({ id }) => id === 1500)?.embedding ?? null);
			assert.ok(origin);
			return rows.flatMap(({ id, embedding }) => {
				const other = vectorOf(embedding);
				if (id === 1500 || !other) return [];
				let [dot, a, b] = [0, 0, 0];
				origin.forEach((x, i) => {
					const y = other[i] as number;
					dot += x * y;
					a += x * x;
					b += y * y;
				});
				const similarity = dot / Math.sqrt(a * b);
				return similarity < 0.4 ? [] : [[id, similarity] as const];
			});
		};
		const found = one();
		assert.ok(found.length > 100 && found.some(([id]) => id > 2048));
		// Enough beliefs and searches for the blocks to be filed.
		for (let search = 0; search < 20; search++) assert.deepEqual(near(), found);
		write.remember(db, { claim: 'Note 1500 on tea and solar number 61', ...fact });
		assert.deepEqual(near(), one());
		// Only the block that holds these is read vector by vector.
		db.exec("UPDATE beliefs SET embedding = x'' WHERE id = 1100");
		db.exec('UPDATE beliefs SET embedding = zeroblob(2048) WHERE id = 1300');
		db.exec('UPDATE beliefs SET superseded_by = 1 WHERE id % 11 = 0');
		for (let search = 0; search < 20; search++) assert.deepEqual(near(), one());
		assert.equal(db.isTransaction, false);
		db.close();
	});

test('a similarity or threshold that is no number is not below anything, transaction or not', () => {
	const db = memory('black tea', 'green tea', 'white tea', 'solar power');
	const near = (threshold: number) =>
		read.listBeliefProximity(db, 1, 9, threshold).map(({ id }) => id);
	const inside = (threshold: number) => {
		db.exec('BEGIN');
		try {
			return near(threshold);
		} finally {
			db.exec('ROLLBACK');
		}
	};
	assert.equal(near(Number.NaN).length, 3);
	assert.deepEqual(inside(Number.NaN), near(Number.NaN));
	const damaged = new Float32Array(256).fill(Number.NaN);
	db.prepare('UPDATE beliefs SET embedding = ? WHERE id = 3').run(new Uint8Array(damaged.buffer));
	assert.ok(near(0.3).includes(3) && !near(0.3).includes(4));
	assert.deepEqual(inside(0.3), near(0.3));
	db.close();
});

test('an id that no number holds exactly is an error, not a gap', () => {
	const db = memory('black tea', 'green tea');
	db.exec('UPDATE beliefs SET id = 9007199254740993 WHERE id = 2');
	assert.throws(() => read.listBeliefProximity(db, 1), { code: 'ERR_OUT_OF_RANGE' });
	db.close();
});

test('garbage collection leaves the vectors of connections in use alone, but not forgotten ones', async () => {
	setFlagsFromString('--expose-gc');
	const collect = runInNewContext('gc') as () => void;
	const turn = () => new Promise((resolve) => setTimeout(resolve, 5));
	const db = memory('black tea', 'green tea');
	let loads = 0; // Remembering has read them already.
	const prepare = db.prepare.bind(db);
	db.prepare = (sql, ...rest) => {
		if (sql.includes('group_concat(embedding')) loads++;
		return prepare(sql, ...rest);
	};
	for (let search = 0; search < 5; search++) {
		read.listBeliefProximity(db, 1);
		await turn();
		collect();
	}
	assert.equal(loads, 0);
	let collected = 0;
	const registry = new FinalizationRegistry(() => collected++);
	for (let index = 0; index < 20; index++) {
		const forgotten = memory('black tea', 'green tea');
		read.listBeliefProximity(forgotten, 1);
		registry.register(forgotten, index);
	}
	for (let round = 0; round < 50 && collected < 12; round++) {
		await turn();
		collect();
	}
	assert.ok(collected >= 12, `${collected} of 20`);
	db.close();
});

test('a hit has to be 55% as relevant as the best one', () => {
	// The last belief left out reaches between 50% and 55%, the last one kept between 55% and 60%.
	const found = (claims: string[], query: string) =>
		read.recall(memory(...claims), query).map(({ id }) => id);
	const others = ['black friday black', 'friday black friday', 'black morning morning'];
	assert.deepEqual(found([...others, 'friday morning friday'], 'friday friday morning'), [4, 2]);
	const alike = [
		'friday black black black',
		'friday black black',
		'black black black black friday',
	];
	const best = 'black morning morning morning friday';
	assert.deepEqual(found([...alike, best], 'morning black friday'), [4, 2]);
});

test('timers may be numbers, as in browsers', () => {
	const script = `
		let last = 0;
		globalThis.setTimeout = () => ++last;
		globalThis.clearTimeout = () => {};
		const { initCodexTables, read, write } = await import(${JSON.stringify(new URL('../dist/index.js', import.meta.url).href)});
		const { DatabaseSync } = await import('node:sqlite');
		const db = new DatabaseSync(':memory:');
		initCodexTables(db);
		for (const claim of ['black tea', 'green tea', 'white tea'])
			write.remember(db, { claim, source: 'explicit', category: 'fact' });
		console.log(read.listBeliefProximity(db, 1, 5, 0.1).length, last > 0);`;
	const run = spawnSync(process.execPath, ['--input-type=module', '--eval', script], {
		encoding: 'utf8',
	});
	assert.equal(run.stdout.trim(), '2 true', run.stderr);
});

test('a source or category that only looks right as text is refused', () => {
	const db = memory('black tea');
	for (const [source, category] of [
		[['explicit'], 'fact'],
		['explicit', ['fact']],
	]) {
		const input = { claim: 'green tea', source: wrong(source), category: wrong(category) };
		assert.throws(() => write.remember(db, input), { name: 'CodexValidationError' });
		assert.throws(() => write.correctBelief(db, 1, input), { name: 'CodexValidationError' });
		assert.equal(write.importBeliefs(db, [input]).committed, false);
	}
	assert.equal(read.listBeliefs(db).length, 1);
});

test('merging into a belief ignores the category, and takes any iterable of any object', () => {
	const db = memory('black tea', 'green tea', 'white tea');
	class Input {
		beliefIds = new Set([1, 2]);
		get claim() {
			return 'all teas';
		}
	}
	const merged = write.mergeBeliefs(db, wrong(new Input()));
	assert.equal(merged.claim, 'all teas');
	const lookalike = wrong({ length: 2, 0: 3, 1: merged.id });
	assert.throws(() => write.mergeBeliefs(db, { beliefIds: lookalike }), TypeError);
	const input = { beliefIds: [merged.id], successorId: 3, category: wrong('no category') };
	assert.equal(write.mergeBeliefs(db, input).category, 'fact');
});

test('a time that could not be read back changes nothing', () => {
	const db = memory('Karo: likes tea', 'Karo: likes green tea');
	const stored = () =>
		['beliefs', 'dismissals', 'query_aliases'].map((name) =>
			db.prepare(`SELECT * FROM ${name}`).all(),
		);
	const before = stored();
	const now = 1.7e18; // in nanoseconds
	for (const late of [
		() => write.remember(db, { claim: 'Bo: likes milk', ...fact }, { now }),
		() => write.dismissProximityPair(db, 1, 2, { now }),
		() => write.addQueryAlias(db, 'chai', 'tea', { now }),
		() => write.confirmBelief(db, 1, { now }),
	]) {
		assert.throws(late, /too large to be represented as a JavaScript number: 17/);
		assert.deepEqual(stored(), before);
	}
});
