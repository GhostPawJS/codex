// Calls every library function of two builds with the same random arguments and compares
// results, thrown errors and the resulting database.
//   node test/parity/library.mjs <candidate dist> <reference dist> [seed] [calls]
import { resolve } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { pathToFileURL } from 'node:url';
import { isDeepStrictEqual } from 'node:util';

const [candidate, reference, seed = '1', calls = '3000'] = process.argv.slice(2);
const load = (directory) => import(pathToFileURL(resolve(directory, 'index.js')));
const sides = await Promise.all(
	[candidate, reference].map(async (directory) => {
		const db = new DatabaseSync(':memory:');
		const api = await load(directory);
		api.initCodexTables(db);
		return { api, db };
	}),
);

const start = 1_760_000_000_000;
const day = 86_400_000;
let clock = start;
Date.now = () => clock;

let state = Number(seed) * 7919 + 1;
const random = () => {
	state = (state * 48271) % 2147483647;
	return state / 2147483647;
};
const below = (count) => Math.floor(random() * count);
const pick = (list) => list[below(list.length)];
const chance = (share) => random() < share;

const words =
	'deploy deploys release tuesday Tuesdays staging api: server memory coffee Café naïve München sqlite node prefers dark mode the is a of v2.1 日本 "quoted" 😀 \ud800 ops: rollback'.split(
		' ',
	);
const claim = () =>
	chance(0.03)
		? pick(['', '  ', '\0', 'x', '!!'])
		: Array.from({ length: 1 + below(7) }, () => pick(words)).join(' ');
const source = () =>
	pick(['explicit', 'observed', 'distilled', 'inferred', chance(0.1) ? 'bad' : 'explicit']);
const category = () =>
	pick(['preference', 'fact', 'procedure', 'capability', chance(0.2) ? 'nope' : 'custom']);
// Revisions with a source or category outside the declared types are a known difference: 0.8.0 let
// them reach SQLite, whose constraint error leaked out; now they fail validation up front.
const known = (make) => {
	for (;;) {
		const value = make();
		if (value !== 'bad' && value !== 'nope') return value;
	}
};
const certainty = () =>
	pick([undefined, undefined, 0, 0.05, 0.4, 0.75, 1, 1.5, -1, Number.NaN, '0.5', null]);
const topic = () =>
	pick([undefined, undefined, undefined, 'deploy', 'ops', chance(0.2) ? ' ' : 'home']);
const provenance = () => pick([undefined, undefined, null, 'session-1', 'https://x.test/a', '']);
let highest = 1;
const id = () => (chance(0.03) ? pick([0, -1, 99999]) : 1 + below(highest + 2));
const now = () => pick([undefined, clock, clock + below(90) * day, clock - day]);
const maybe = (record) =>
	chance(0.3)
		? undefined
		: Object.fromEntries(
				Object.entries(record).filter(([, value]) => value !== undefined || chance(0.3)),
			);

const write = {
	remember: () => [
		{
			claim: claim(),
			source: source(),
			category: category(),
			...maybe({
				certainty: certainty(),
				topic: topic(),
				provenance: provenance(),
				allowDuplicate: chance(0.2),
			}),
		},
		maybe({ now: now(), skipProximity: chance(0.3) }),
	],
	confirmBelief: () => [id(), maybe({ now: now(), provenance: provenance() })],
	correctBelief: () => [
		id(),
		{
			claim: claim(),
			...maybe({
				source: known(source),
				category: known(category),
				certainty: certainty(),
				topic: topic(),
				provenance: provenance(),
			}),
		},
		maybe({ now: now(), skipProximity: chance(0.3) }),
	],
	deferBelief: () => [
		id(),
		clock + below(30) * day,
		maybe({ now: now(), provenance: provenance() }),
	],
	forgetBelief: () => [
		id(),
		maybe({ now: now(), successorId: pick([undefined, id()]), provenance: provenance() }),
	],
	mergeBeliefs: () => [
		{
			beliefIds: Array.from({ length: below(4) }, id),
			...maybe({
				claim: claim(),
				source: known(source),
				category: known(category),
				certainty: certainty(),
				successorId: pick([undefined, undefined, id()]),
				topic: topic(),
				provenance: provenance(),
			}),
		},
		maybe({ now: now() }),
	],
	deleteBelief: () => [chance(0.15) ? id() : 99999],
	dismissProximityPair: () => [id(), id(), maybe({ now: now() })],
	importBeliefs: () => [
		chance(0.05)
			? pick([null, {}, 'x', undefined])
			: Array.from({ length: below(4) }, () =>
					chance(0.08)
						? pick([null, 1, {}, { claim: 1 }, []])
						: {
								claim: claim(),
								source: source(),
								category: category(),
								topic: topic(),
								allowDuplicate: pick([undefined, true, false, chance(0.1) ? 'yes' : undefined]),
							},
				),
		maybe({ dryRun: chance(0.3) }),
	],
	addQueryAlias: () => [pick([...words, '']), pick([...words, ' ']), maybe({ now: now() })],
	removeQueryAlias: () => [pick(words), pick(words)],
};
const read = {
	recall: () => [
		chance(0.1)
			? pick(['"deploy release"', '""', '"', 'a OR b', 'claim:deploy', '*', ''])
			: claim(),
		maybe({
			now: now(),
			limit: pick([undefined, 0, 1, 5]),
			minScore: pick([undefined, 0, 0.02]),
			topic: topic(),
			prefix: pick([undefined, undefined, 'dep', 'API']),
			fts: chance(0.2),
			category: pick([undefined, 'fact', '']),
			source: pick([undefined, undefined, 'observed']),
		}),
	],
	getBeliefDetail: () => [id(), now()],
	getBeliefLineage: () => [id(), now()],
	getStatus: () => [now()],
	getTrends: () => [],
	listBeliefProximity: () => [id(), pick([undefined, 1, 50]), pick([undefined, 0, 0.3]), now()],
	listBeliefs: () => [
		maybe({ topic: pick([undefined, 'deploy']), limit: pick([undefined, 3]), now: now() }),
	],
	listFlags: () => [now()],
	listLog: () => [pick([undefined, 1, 100])],
	listQueryAliases: () => [],
};
const toolInput = {
	search_codex: () => ({ query: claim(), limit: pick([undefined, 2]) }),
	review_codex: () => ({
		view: pick(['flags', 'status', 'log', 'trends', 'duplicates', 'list', 'zzz']),
		byPrefix: chance(0.3),
		crossEntity: chance(0.5),
		now: clock,
	}),
	inspect_codex_item: () => ({ beliefId: id() }),
	remember_belief: () => ({ claim: claim(), source: source(), category: category() }),
	revise_belief: () => ({
		action: pick(['confirm', 'correct', 'merge', 'forget', 'defer', 'x']),
		...maybe({
			beliefId: id(),
			beliefIds: [id(), id()],
			claim: claim(),
			deferredUntil: clock + day,
			successorId: id(),
		}),
	}),
	retire_belief: () => ({ beliefId: chance(0.1) ? id() : 99999 }),
	dismiss_proximity: () => ({ beliefA: id(), beliefB: id() }),
	import_beliefs: () => ({ items: [{ claim: claim(), source: source(), category: category() }] }),
};
const helpers = {
	stringSchema: () => ['d'],
	numberSchema: () => ['d'],
	integerSchema: () => ['d'],
	booleanSchema: () => ['d'],
	nullableStringSchema: () => ['d'],
	arraySchema: () => [{ type: 'string' }, 'd'],
	objectSchema: () => [{ a: { type: 'string' } }, pick([undefined, ['a']]), pick([undefined, 'd'])],
	enumSchema: () => [['a', 'b'], 'd'],
	literalSchema: () => ['a', 'd'],
	oneOfSchema: () => [[{ type: 'string' }], 'd'],
	toolWarning: () => ['no_match', 'm'],
	toolSuccess: () => [
		's',
		{ a: 1 },
		maybe({
			next: pick([undefined, [], [{ kind: 'x' }]]),
			warnings: pick([[], [{ code: 'c' }]]),
			entities: pick([undefined, [{ id: 1 }]]),
		}),
	],
	toolNoOp: () => ['s', null, maybe({ next: [{ kind: 'x' }] })],
	toolNeedsClarification: () => ['ambiguous_action', 'q?', ['a'], maybe({ entities: [] })],
	toolFailure: () => ['domain', 'not_found', 's', 'm', maybe({ next: [] })],
	inspectItemNext: () => [id(), pick([undefined, '', 'a claim'])],
	useToolNext: () => ['t', 'm', pick([undefined, { a: 1 }])],
	reviewViewNext: () => ['flags', 'm'],
	retryNext: () => ['m', pick([undefined, { a: 1 }])],
	searchNext: () => ['q', 'm'],
	dismissNext: () => [1, 2],
	reviseNext: () => ['confirm', 1, 'm'],
	beliefNotFoundHints: () => [id()],
	toBeliefIdRef: () => [1, pick([undefined, 'c'])],
	toBeliefRef: () => [{ id: 3, claim: 'c' }],
	toDismissalRef: () => [{ beliefA: 1, beliefB: 2 }],
	summarizeCount: () => [below(3), 'entry', pick([undefined, 'entries'])],
	getCodexToolByName: () => [pick(['nope'])],
	translateToolError: () => [
		pick(['text', null, undefined, new TypeError('type'), { a: 1 }]),
		maybe({ summary: pick([undefined, 'sum']), next: pick([undefined, []]) }),
	],
};

const run = ({ api, db }, group, name, args) => {
	try {
		if (group === 'handler')
			return { value: api.tools.getCodexToolByName(name).handler(db, ...args) };
		return { value: group === 'tools' ? api.tools[name](...args) : api[group][name](db, ...args) };
	} catch (error) {
		return {
			error: String(error),
			name: error?.constructor?.name.length > 2 ? error.constructor.name : undefined,
			code: error?.code,
			domain: api.isCodexError(error),
			known: error instanceof Error,
		};
	}
};
const rows = ({ db }) =>
	['beliefs', 'dismissals', 'query_aliases'].map((table) =>
		db.prepare(`SELECT * FROM ${table} ORDER BY 1, 2`).all(),
	);

let differences = 0;
let failures = 0;
const compare = (label, [next, before]) => {
	// Constructor names are checked separately: the bundle may shorten them.
	delete next.name;
	delete before.name;
	if (before.error) failures++;
	if (isDeepStrictEqual(next, before) && JSON.stringify(next) === JSON.stringify(before)) return;
	if (++differences <= 12)
		console.log(
			`✗ ${label}\n  new: ${JSON.stringify(next)?.slice(0, 600)}\n  old: ${JSON.stringify(before)?.slice(0, 600)}`,
		);
};
const plans = [
	...Object.entries(write).map((entry) => ['write', ...entry]),
	...Object.entries(write).map((entry) => ['write', ...entry]),
	...Array.from({ length: 8 }, () => ['write', 'remember', write.remember]),
	...Object.entries(read).map((entry) => ['read', ...entry]),
	...Object.entries(toolInput).map(([name, make]) => ['handler', name, () => [make()]]),
	...Object.entries(helpers).map((entry) => ['tools', ...entry]),
];
for (let call = 0; call < Number(calls); call++) {
	const [group, name, make] = pick(plans);
	const args = make();
	clock += below(day / 4);
	compare(
		`${name}(${JSON.stringify(args)})`,
		sides.map((side) => run(side, group, name, args)),
	);
	if (call % 100 === 99 || call === Number(calls) - 1)
		compare(
			`database after ${call + 1} calls`,
			sides.map((side) => ({ value: rows(side) })),
		);
	highest = sides[1].db.prepare('SELECT max(id) AS id FROM beliefs').get().id ?? 1;
}

const shape = (value, path = '') =>
	typeof value === 'function'
		? [`${path}()`]
		: value && typeof value === 'object'
			? Object.keys(value)
					.sort()
					.flatMap((key) => shape(value[key], `${path}.${key}`))
			: [`${path}=${JSON.stringify(value)}`];
compare(
	'exports',
	sides.map(({ api }) => ({ value: shape({ ...api }) })),
);
console.log(`${calls} calls (${failures} raised), ${differences} differences`);
process.exitCode = differences ? 1 : 0;
