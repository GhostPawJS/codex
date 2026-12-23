/**
 * What the library answers about databases that other programs have written to, recorded from
 * release 0.8.0 (`recorded_library.json`). Record again, from the build that `CODEX_LIBRARY` names,
 * with `node --experimental-strip-types test/recorded_library.ts`.
 */
import { writeFileSync } from 'node:fs';
import { DatabaseSync } from 'node:sqlite';
import { fileURLToPath, pathToFileURL } from 'node:url';

const library = process.env.CODEX_LIBRARY;
const codex: typeof import('../dist/index.js') = await import(
	library ? pathToFileURL(library).href : new URL('../dist/index.js', import.meta.url).href
);
const { read, write, tools, initCodexTables } = codex;
const day = 86_400_000;
const now = 1_800_000_000_000;
const fact = { source: 'explicit', category: 'fact' } as const;
// biome-ignore lint/suspicious/noExplicitAny: some of these calls are wrong on purpose
type Loose = any;

function database(...claims: string[]) {
	const db = new DatabaseSync(':memory:');
	initCodexTables(db);
	for (const [index, claim] of claims.entries())
		write.remember(db, { claim, ...fact }, { now: now - 30 * day + index });
	return db;
}

/** Everything that can be read. */
function everything(db: DatabaseSync, ...queries: string[]) {
	const ids = (db.prepare('SELECT id FROM beliefs ORDER BY id').all() as { id: number }[]).map(
		({ id }) => id,
	);
	return {
		flags: read.listFlags(db, now),
		status: read.getStatus(db, now),
		trends: read.getTrends(db),
		log: read.listLog(db),
		details: ids.map((id) => attempt(() => read.getBeliefDetail(db, id, now))),
		lineage: ids.map((id) => attempt(() => read.getBeliefLineage(db, id, now))),
		near: ids.map((id) => attempt(() => read.listBeliefProximity(db, id, 9, 0.2, now))),
		duplicates: tools.reviewCodexToolHandler(db, {
			view: 'duplicates',
			crossEntity: true,
			now,
		} as Loose),
		found: queries.map((query) => attempt(() => read.recall(db, query, { now }))),
	};
}

function attempt(run: () => unknown) {
	try {
		return run() ?? null;
	} catch (error) {
		const { name, message, code } = error as Error & { code?: unknown };
		return { name, message, code };
	}
}

const tea = ['Karo: drinks tea', 'Karo: drinks green tea', 'Mira: drinks tea', 'water is wet'];
const change = (sql: string, claims = tea, queries = ['karo tea', 'drinks']) => {
	const db = database(...claims);
	db.exec(sql);
	return everything(db, ...queries);
};
const link = (id: number, to: number, reason: string | null) =>
	`UPDATE beliefs SET superseded_by=${to}, superseded_reason=${reason === null ? 'NULL' : `'${reason}'`} WHERE id=${id};`;

export const cases: Record<string, () => unknown> = {
	'nothing at all': () => change('', [], ['tea', '', '...', '"tea"']),
	'a vector of another size': () =>
		change("UPDATE beliefs SET embedding=x'0000803f0000803f' WHERE id=2"),
	'an empty vector': () => change("UPDATE beliefs SET embedding=x'' WHERE id=1"),
	'a vector of zeros': () => change('UPDATE beliefs SET embedding=zeroblob(1024) WHERE id=1'),
	'vectors of zeros': () => change('UPDATE beliefs SET embedding=zeroblob(1024)'),
	'origins that were never filled in': () =>
		change(
			"DROP TRIGGER beliefs_origin_update; UPDATE beliefs SET provenance='mail', provenance_sources='' WHERE id=1; UPDATE beliefs SET provenance_sources='' WHERE id=2",
		),
	'supersession without reasons': () =>
		change(link(1, 2, null) + link(2, 3, null) + link(4, 4, null)),
	'a merge without reasons': () => change(link(1, 3, null) + link(2, 3, null)),
	'a chain of corrections': () => change(`${link(1, 2, 'corrected')}${link(2, 3, 'corrected')}`),
	'a circle': () => change(link(1, 2, 'corrected') + link(2, 1, 'corrected')),
	'an empty reason': () => change(link(1, 2, '')),
	'a successor that is gone': () =>
		change(`PRAGMA foreign_keys=OFF; ${link(1, 99, 'corrected')}${link(2, 1, 'corrected')}`),
	'years before Christ and far ahead': () =>
		change(
			'UPDATE beliefs SET created_at=-70000000000000, verified_at=-70000000000000 WHERE id=1; UPDATE beliefs SET created_at=7000000000000000, verified_at=7000000000000000 WHERE id=2',
		),
	'very often confirmed': () => change('UPDATE beliefs SET evidence=id*id*id, certainty=0.2*id'),
	'only common words': () => {
		const claims = Array.from({ length: 24 }, (_, index) => `tea number${index % 3} x${index}`);
		return change('', claims, ['tea', 'tea number1', 'tea zebra', 'tex', 'numbre1']);
	},
	'more beliefs than are ranked': () => {
		const db = database();
		db.exec('BEGIN');
		db.exec('ROLLBACK');
		write.importBeliefs(
			db,
			Array.from({ length: 330 }, (_, index) => ({ claim: `tea: number ${index}`, ...fact })),
			{ now: now - 30 * day } as Loose,
		);
		db.exec(`UPDATE beliefs SET created_at=${now - 30 * day}, verified_at=${now - 30 * day}`);
		return ['tea', 'tea number', 'tea 320'].map((query) =>
			read.recall(db, query, { now, limit: 400 }),
		);
	},
	'tables that cannot be made': () => {
		const db = new DatabaseSync(':memory:');
		db.exec('CREATE VIEW beliefs AS SELECT 1 AS id');
		const first = attempt(() => initCodexTables(db));
		db.exec('BEGIN');
		const second = attempt(() => initCodexTables(db));
		db.exec('COMMIT');
		return [first, second, db.prepare('SELECT name FROM sqlite_master ORDER BY name').all()];
	},
	'letters outside of ASCII': () =>
		change(
			'',
			['Müller: mag Tee', 'Ünal: nal', 'ß: x', '日本: tea', ': tea', 'tea:', 'nal: x'],
			['müller', 'nal', 'm', '日本', 'tea', '"mag tee"', 'ß'],
		),
	'a caller in a transaction': () => {
		const db = database(...tea);
		db.exec('BEGIN');
		db.exec('SAVEPOINT mine');
		const tables = attempt(() => initCodexTables(db));
		db.exec('ROLLBACK');
		return [tables, everything(db, 'tea')];
	},
	'topics that come and go': () => {
		const db = database(...tea);
		const id = (belief: { id: number }) => belief.id;
		return [
			attempt(() => id(write.remember(db, { claim: 'x', ...fact, topic: ' ' }))),
			attempt(() => id(write.remember(db, { claim: 'x', ...fact, topic: 'a' }, { now }))),
			attempt(() => id(write.correctBelief(db, 1, { claim: 'Karo: sips', topic: 'b' }, { now }))),
			attempt(() =>
				id(
					write.mergeBeliefs(db, { beliefIds: [2, 3], successorId: 2, topic: 'c' } as Loose, {
						now,
					}),
				),
			),
			read.listBeliefs(db, { topic: 'c', now } as Loose),
			read.listBeliefs(db, { limit: -1, now } as Loose),
			read.recall(db, 'tea', { topic: 'c', now } as Loose),
			read.recall(db, 'tea', { category: 'nothing', now } as Loose),
			read.recall(db, 'tea', { prefix: ' karo', now } as Loose),
			read.recall(db, 'tea', { limit: 1, now } as Loose),
		];
	},
	'wrong imports': () => {
		const db = database();
		return [
			null,
			'text',
			[null],
			[{ claim: 'a' }],
			[{ claim: 'a', ...fact, provenance: 5 }],
			[{ claim: 'a', ...fact, allowDuplicate: 'yes' }],
			[{ claim: ' ', ...fact }],
		].map((input) => attempt(() => write.importBeliefs(db, input as Loose)));
	},
	'helpers of the tools': () => [
		tools.nullableStringSchema('a'),
		tools.literalSchema('x', 'b'),
		tools.enumSchema(['x', 'y'], 'c'),
		tools.stringSchema('d'),
		tools.arraySchema(tools.numberSchema('e'), 'f'),
		tools.objectSchema({ a: tools.booleanSchema('g') }, ['a'], 'h'),
		tools.oneOfSchema([tools.stringSchema('i'), tools.integerSchema('j')], 'k'),
		tools.toolSuccess('a', { b: 1 }),
		tools.toolNoOp('a', { b: 1 }, { entities: [], next: [], warnings: [] }),
		tools.toolNeedsClarification('missing_required_fields' as Loose, 'which?', ['a']),
		tools.toolFailure('domain' as Loose, 'state' as Loose, 'a', 'b'),
		tools.toDismissalRef({ beliefA: 1, beliefB: 2 } as Loose),
		tools.summarizeCount(1, 'belief'),
		tools.summarizeCount(2, 'belief'),
		tools.summarizeCount(2, 'entry', 'entries'),
		tools.inspectItemNext(1),
		tools.beliefNotFoundHints(3),
		...[
			new codex.CodexConflictError('a'),
			new codex.CodexInvariantError('b'),
			new codex.CodexNotFoundError('c'),
			new codex.CodexStateError('d'),
			new codex.CodexValidationError('e'),
			new Error('f'),
			new TypeError('g'),
			'h',
			5,
			null,
			undefined,
		].map((error) => attempt(() => tools.translateToolError(error))),
		tools.defineCodexTool(tools.searchCodexTool).name,
	],
};

/** As it would be sent to someone; numbers keep every digit. */
export const answer = (name: string): unknown =>
	JSON.parse(JSON.stringify(cases[name]?.() ?? null));

if (process.argv[1] === fileURLToPath(import.meta.url))
	writeFileSync(
		fileURLToPath(new URL('./recorded_library.json', import.meta.url)),
		`${JSON.stringify(Object.fromEntries(Object.keys(cases).map((name) => [name, answer(name)])))}\n`,
	);
