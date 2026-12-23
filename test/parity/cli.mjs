// Runs the same command lines against two CLIs and reports every difference in stdout, stderr and
// exit code. A native candidate reads the shared clock through a library that `dune build @clock`
// makes and FROZEN_CLOCK=_build/default/test/frozen_clock.so names.
// Usage: node test/parity/cli.mjs <candidate> <reference.js> [seed] [commands]
import { spawnSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { differences } from './database.mjs';

const [candidate, reference] = process.argv.slice(2, 4).map((path) => resolve(path));
const [seed = '1', commands = '6'] = process.argv.slice(4);
const root = mkdtempSync(join(tmpdir(), 'codex-parity-'));
let state = Number(seed) * 2654435761 + 1;
const random = () => {
	state = (Math.imul(state ^ (state >>> 15), 0x2c1b3c6d) + 0x9e3779b9) >>> 0;
	return ((state ^ (state >>> 13)) >>> 0) / 4294967296;
};
const pick = (list) => list[Math.floor(random() * list.length)];

// Both processes see the same clock, which advances by a few hours per command.
let clock = 1_780_000_000_000;
const frozen = new URL('./frozen_clock.mjs', import.meta.url).pathname;
const command = (file) =>
	file.endsWith('.js') ? [process.execPath, ['--import', frozen, file]] : [file, []];
function run(file, name, args, input, env) {
	const cwd = join(root, name);
	const [bin, prefix] = command(file);
	const result = spawnSync(bin, [...prefix, ...args], {
		cwd,
		input: input ?? '',
		encoding: 'utf8',
		env: {
			PATH: process.env.PATH,
			HOME: cwd,
			TZ: 'Europe/Berlin',
			CODEX_TEST_NOW: String(clock),
			DYLD_INSERT_LIBRARIES: process.env.FROZEN_CLOCK ?? '',
			LD_PRELOAD: process.env.FROZEN_CLOCK ?? '',
			...env,
		},
	});
	return { stdout: result.stdout, stderr: result.stderr, status: result.status ?? result.signal };
}
// Only paths and the build variant may differ.
const scrub = (text, name) =>
	text
		.replaceAll(join('/private', root, name), '<cwd>')
		.replaceAll(join(root, name), '<cwd>')
		.replace(/\((npm|binary, [a-z0-9-]+|library)\)/g, '(<variant>)')
		.replace(/"variant":"\w+","target":("[\w-]+"|null)/g, '<variant>');

const words =
	'deploy tuesday Café api: Server likes coffee tea ÜBER python node sqlite memory the a user Maria: München 42 v2.1 naïve release staging'.split(
		' ',
	);
const claim = () =>
	Array.from({ length: 1 + Math.floor(random() * 7) }, () => pick(words)).join(' ');
const sources = ['explicit', 'observed', 'distilled', 'inferred'];
const categories = ['preference', 'fact', 'procedure', 'capability', 'custom'];
const id = () => String(1 + Math.floor(random() * 14));
const maybe = (chance, ...args) => (random() < chance ? args : []);
const output = () =>
	pick([[], ['--json'], ['--json', '--compact'], ['--compact'], ['-q'], ['-j', '-q']]);
const steps = [
	() => [
		'belief',
		'add',
		claim(),
		'--source',
		pick(sources),
		'--category',
		pick(categories),
		...maybe(0.3, '--certainty', pick(['0', '0.5', '0.33', '1', '0.77', '2'])),
		...maybe(0.3, '--provenance', pick(['chat:1', 'https://x.y', 'mail'])),
		...maybe(0.2, '--topic', pick(['ops', 'food', ' '])),
		...maybe(0.1, '--allow-duplicate'),
	],
	() => [
		'search',
		claim(),
		...maybe(0.2, '--limit', pick(['1', '3', '-1', '0'])),
		...maybe(0.15, '--prefix', pick(['maria:', 'CAFÉ', 'deploy'])),
		...maybe(0.15, '--category', pick(categories)),
		...maybe(0.1, '--source', pick(sources)),
		...maybe(0.1, '--fts'),
		...maybe(0.1, '--min-score', '0.05'),
		...maybe(0.1, '--topic', 'ops'),
	],
	() => ['search', `"${pick(words)} ${pick(words)}"`],
	() => ['search', pick(['deplyo', 'coffe', 'pythn', 'memmory', '***', '""', '"'])],
	() => ['belief', 'show', id()],
	() => ['show', id(), id()],
	() => ['belief', 'confirm', id(), ...maybe(0.3, '--provenance', 'seen')],
	() => [
		'belief',
		'correct',
		id(),
		'--claim',
		claim(),
		...maybe(0.3, '--certainty', '0.61'),
		...maybe(0.2, '--source', pick(sources)),
	],
	() => [
		'belief',
		'merge',
		id(),
		id(),
		...maybe(0.8, '--claim', claim()),
		...maybe(0.2, '--successor-id', id()),
	],
	() => ['belief', 'forget', id(), ...maybe(0.3, '--successor-id', id())],
	() => [
		'belief',
		'defer',
		id(),
		'--deferred-until',
		pick([
			'+3d',
			'tomorrow',
			'2031-02-28',
			'31.12.2030',
			'2031-02-30',
			'soon',
			'2030-01-01T10:00Z',
			'2030-06-01T10:00:05.25+02:00',
			'5',
			'1999999999999',
		]),
	],
	() => ['belief', 'retire', id()],
	() => ['proximity', 'dismiss', id(), id()],
	() => [
		'review',
		pick(['flags', 'status', 'log', 'trends', 'duplicates', 'list', 'nope']),
		...maybe(0.2, '--limit', '2'),
		...maybe(0.3, '--now', pick(['+30d', '+200d', '2030-01-01'])),
		...maybe(0.3, '--cross-entity'),
		...maybe(0.3, '--by-prefix'),
	],
	() => [
		'alias',
		...pick([
			['list'],
			['add', pick(words), pick(words)],
			['remove', pick(words), pick(words)],
			['add', 'k8s', 'kubernetes'],
			['nope'],
		]),
	],
	() => [
		'belief',
		'import',
		JSON.stringify(
			Array.from({ length: 3 }, () => ({
				claim: claim(),
				source: pick([...sources, 'bad']),
				category: pick(categories),
				...(random() < 0.2 ? { certainty: random() } : {}),
			})),
		),
		...maybe(0.3, '--dry-run'),
	],
];

const fixed = [
	[],
	['--help'],
	['-h'],
	['help'],
	['help', 'belief'],
	['--version'],
	['-V'],
	['-v'],
	['version'],
	['version', '--json'],
	['--version', '--short'],
	['--version', '-q'],
	['tools'],
	['tools', '--json'],
	['skill'],
	['skill', '--list'],
	['skill', '--help'],
	['skill', 'capture-beliefs-well'],
	['skill', 'capture-belief-wel'],
	['skill', 'x', '--json'],
	['skill', '--list', '--json'],
	['migrate', '--help'],
	['migrate', 'x'],
	['migrate'],
	['migrate', '--json'],
	['alias', '--help'],
	['alias'],
	['completions'],
	['completions', 'bash'],
	['completions', 'zsh'],
	['completions', 'fish', '--json'],
	['search'],
	['search', '--help'],
	['belief'],
	['belief', '--help'],
	['belief', 'nope'],
	['nope'],
	['nope', '--json'],
	['--nope'],
	['search', 'x', '--nope'],
	['search', 'x', '--limt', '3'],
	['search', 'x', '--limit'],
	['search', 'x', '--limit', 'abc'],
	['search', 'x', '--limit', '1.5'],
	['search', 'x', 'y'],
	['search', 'x', '--limit=2'],
	['search', 'x', '--no-fts'],
	['search', 'x', '--no-limit'],
	['--db'],
	['--db', '--json'],
	['--db='],
	['belief', 'show'],
	['belief', 'show', 'x'],
	['belief', 'show', '1', '2', '999', '--json'],
	['belief', 'show', '999'],
	['get', '1'],
	['show', '-q', '1', '2'],
	['belief', 'add', '--help'],
	['belief', 'confirm', '--help'],
	['belief', 'correct', '--help'],
	['belief', 'merge', '--help'],
	['belief', 'forget', '--help'],
	['belief', 'defer', '--help'],
	['belief', 'retire', '--help'],
	['belief', 'import', '--help'],
	['proximity', 'dismiss', '--help'],
	['review', '--help'],
	['show', '--help'],
	['belief', 'show', '--help', '--json'],
	['belief', 'add', 'x'],
	['belief', 'add', '', '--source', 'explicit', '--category', 'fact'],
	['belief', 'add', 'x', '--source', 'bad', '--category', 'fact'],
	['belief', 'add', '-c', 'short claim', '--source', 'explicit', '--category', 'fact'],
	['belief', 'add', '--', '-dash claim', '--source'],
	['belief', 'merge', '1'],
	['belief', 'merge', '1', '1', '--claim', 'x'],
	['belief', 'defer', '1'],
	['belief', 'correct', '1'],
	['describe'],
	['describe', 'nope'],
	['describe', 'search_codex', '--json'],
	...[
		'search_codex',
		'review_codex',
		'inspect_codex_item',
		'remember_belief',
		'revise_belief',
		'retire_belief',
		'dismiss_proximity',
		'import_beliefs',
	].map((tool) => ['describe', tool]),
	['call'],
	['call', 'nope'],
	['call', 'search_codex'],
	['call', 'search_codex', '{}'],
	['call', 'search_codex', '{"query":"deploy"}'],
	['call', 'search_codex', '{"query":""}'],
	['call', 'search_codex', '{"query":5}'],
	['call', 'search_codex', 'nope'],
	['call', 'search_codex', '{'],
	['call', 'search_codex', '{}', 'x'],
	['call', 'Search-Codex', '{"query":"deploy","limit":1}', '--compact'],
	['call', 'inspect_codex_item', '{"beliefId":1.5}'],
	['call', 'inspect_codex_item', '{"beliefId":999}'],
	['call', 'revise_belief', '{"action":"confirm"}'],
	['call', 'revise_belief', '{"action":"correct","beliefId":1}'],
	['call', 'revise_belief', '{"action":"merge"}'],
	['call', 'revise_belief', '{"action":"defer"}'],
	['call', 'revise_belief', '{"action":"bad"}'],
	['call', 'import_beliefs', '{}'],
	['call', 'import_beliefs', '{"items":[1]}'],
	[
		'call',
		'remember_belief',
		'{"claim":"tab\\there \\u00fc \\ud83d\\ude00 \\ud83d","source":"explicit","category":"fact"}',
	],
	['search_codex', '--query', 'deploy'],
	['search-codex', '--query', 'deploy', '--limit', '2'],
	['search_codex', '--nope', '1'],
	['search_codex', 'x'],
	['search_codex', '--query'],
	['search_codex', '--query', 'x', '--fts'],
	['search_codex', '--query', 'x', '--fts', 'maybe'],
	['revise_belief', '--action', 'merge', '--belief-ids', '1', '--beliefIds', '2', '--claim', 'x y'],
	['retire_belief', '--belief-id', '99'],
	['inspect_codex_item', '--belief-id', '1', '--json'],
	['search', 'deploy', '--db=other.db'],
	['search', 'x', '--db', 'missing.db', '--json'],
	['belief', 'import', '@missing.json'],
	['belief', 'import', 'items.json'],
	['belief', 'import', '@items.json'],
	['belief', 'import', '@@literal'],
	['belief', 'import', '[1,2'],
	['belief', 'import', '{"claim":1}\n{bad'],
	['review', 'flags', '--now', 'bad'],
	['review', 'status', '--no-color'],
	['review'],
];
const withInput = [
	[['call', 'search_codex', '-'], '{"query":"deploy"}'],
	[['search', '-'], '{"query":"deploy"}'],
	[['search'], '{"query":"deploy","limit":1}'],
	[['search'], '[1]'],
	[['search'], '{bad'],
	[
		['belief', 'import', '-'],
		'{"claim":"piped one","source":"explicit","category":"fact"}\r\n\n{"claim":"piped two","source":"observed","category":"fact"}',
	],
	[['belief', 'import', '@-'], '[]'],
	[['belief', 'import'], ''],
	[['call', 'search_codex'], ''],
	[['belief', 'add', '-'], '{"claim":"via stdin","source":"explicit","category":"fact"}'],
];

let total = 0;
let failures = 0;
const statuses = {};
function compare(args, input, env) {
	const a = run(candidate, 'a', args, input, env);
	const b = run(reference, 'b', args, input, env);
	statuses[b.status] = (statuses[b.status] ?? 0) + 1;
	total++;
	clock += Math.floor(random() * 4e7);
	for (const key of ['stdout', 'stderr', 'status']) {
		const [left, right] = [a[key], b[key]].map((value, index) =>
			typeof value === 'string' ? scrub(value, index ? 'b' : 'a') : value,
		);
		if (left === right) continue;
		failures++;
		if (failures > 25) return;
		const l = String(left).split('\n');
		const r = String(right).split('\n');
		const at = l.findIndex((line, index) => line !== r[index]);
		console.log(
			`✗ ${JSON.stringify(args)}${input ? ` < ${JSON.stringify(input)}` : ''} [${key}]\n  new: ${JSON.stringify((l[at] ?? '<missing>').slice(0, 400))}\n  old: ${JSON.stringify((r[at] ?? '<missing>').slice(0, 400))}`,
		);
		return;
	}
}
for (const name of ['a', 'b']) {
	mkdirSync(join(root, name));
	writeFileSync(
		join(root, name, 'items.json'),
		'[{"claim":"from file","source":"explicit","category":"fact","topic":"t"}]',
	);
}
if (commands === 'fixed') {
	for (let n = 0; n < 6; n++) compare(steps[0]());
	for (const args of fixed) compare(args);
	for (const [args, input] of withInput) compare(args, input);
	compare(['search', 'deploy'], '', { GHOSTPAW_OUTPUT: 'json' });
	compare(['search', 'deploy'], '', { GHOSTPAW_QUIET: '1' });
	compare(['search', 'deploy'], '', { GHOSTPAW_CODEX_DB: 'env.db' });
	compare(['belief', 'add', 'x', '--source', 'explicit', '--category', 'fact'], '', {
		GHOSTPAW_CODEX_DB: 'items.json/x/y.db',
	});
	compare(['belief', 'add', 'x', '--source', 'explicit', '--category', 'fact'], '', {
		GHOSTPAW_CODEX_DB: 'items.json',
	});
	compare(['search', 'x'], '', { GHOSTPAW_CODEX_DB: 'items.json' });
} else
	for (let n = 0; n < Number(commands); n++)
		compare([...pick(n < 12 ? steps.slice(0, 1) : steps)(), ...output()]);
for (const problem of differences(
	join(root, 'a/.ghostpaw/codex.db'),
	join(root, 'b/.ghostpaw/codex.db'),
)) {
	failures++;
	console.log(`✗ database ${problem}`);
}
rmSync(root, { recursive: true });
console.log(`${total} commands, ${failures} differences, exit codes ${JSON.stringify(statuses)}`);
process.exitCode = failures ? 1 : 0;
