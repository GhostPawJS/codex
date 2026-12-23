/**
 * Command lines whose complete output was recorded from release 0.8.0 (`recorded_cli.json`).
 * Record again, from the program that `CODEX_CLI` names, with
 * `node --experimental-strip-types test/surface/recorded_sessions.ts`.
 */
import { mkdtempSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { type CliResult, runCli } from '../support/cli.ts';

/** Arguments, and what is typed in. */
export type Step = readonly [args: readonly string[], input?: string];

const line = (text: string): Step => [text.split(' ')];
const add = (claim: string, ...more: string[]): Step => [
	['belief', 'add', claim, '--source', 'explicit', '--category', 'fact', ...more],
];
const now = (value: string): Step => [['review', 'log', '--now', value]];
const defer = (value: string): Step => [['belief', 'defer', '1', `--deferred-until=${value}`]];
const call = (tool: string, input: unknown): Step => [['call', tool, JSON.stringify(input)]];
const mcp = (...messages: unknown[]): Step => [
	['mcp'],
	messages
		.map((message) => `${typeof message === 'string' ? message : JSON.stringify(message)}\n`)
		.join(''),
];
const meta = {
	'io.modelcontextprotocol/protocolVersion': '2026-07-28',
	'io.modelcontextprotocol/clientCapabilities': {},
};
const request = (id: unknown, method: string, params: unknown = { _meta: meta }) => ({
	jsonrpc: '2.0',
	id,
	method,
	params,
});

export const sessions: Record<string, readonly Step[]> = {
	'rare lines': [
		add('Karo: drinks tea'),
		add('Karo: drinks green tea'),
		line('search tea --version'),
		line('search tea --version --json'),
		line('search tea --version --quiet'),
		line('search tea --no-color'),
		line('--no-color status'),
		[['belief', 'show', '1', '--json', '--compact', '--no-color']],
		[['belief', 'confirm', '-'], '[1]'],
		[['belief', 'confirm', '-'], '"text"'],
		[['belief', 'confirm', '-', '--json'], 'null'],
		[['belief', 'confirm', '-'], '{'],
		[['belief', 'confirm', '-'], '{"beliefId":1}'],
		line('belief show 1 2 99'),
		line('belief show 1 2 99 --json'),
		line('belief show 1 99 --quiet'),
		line('belief show'),
		line('belief correct 1 --claim=Karo:_drinks_tea'),
		[['belief', 'correct', '1', 'Karo: drinks tea']],
		[['belief', 'correct', '1', 'Karo: drinks tea', '--json']],
		line('belief forget 1 --successor-id 2'),
		line('belief forget 1 --superseded-by 2'),
		call('retire_belief', { beliefId: 2, action: 'forget' }),
		call('revise_belief', { action: 'forget', beliefId: 2, supersededBy: 1 }),
		call('dismiss_proximity', { beliefA: 1, beliefB: 1 }),
		line('review flags --json'),
		line('review trends'),
		line('nonsense --json'),
		line('nonsense -j -q'),
		line('search tea --db'),
		line('search tea --limit many --json'),
	],
	dates: [
		add('Karo: drinks tea'),
		...[
			'2026-02-29',
			'2024-02-29',
			'2000-02-29',
			'1900-02-29',
			'2026-04-31',
			'2026-13-01',
			'2026-00-10',
			'2026-01-00',
			'31.12.2026',
			'31.11.2026',
			'2026-06-01T10:00Z',
			'2026-06-01T10:00:30Z',
			'2026-06-01T10:00:30.5Z',
			'2026-06-01T10:00:30.123456Z',
			'2026-06-01T10:00:30.Z',
			'2026-06-01T10:00:3Z',
			'2026-06-01T10:00:30.1x3Z',
			'2026-06-01T10:00+02:00',
			'2026-06-01T10:00-05:30',
			'2026-06-01T10:00+24:00',
			'2026-06-01T10:00+02:60',
			'2026-06-01T10:00',
			'2026-06-01 10:00Z',
			'2026-06-01T24:00Z',
			'2026-06-01T24:00:00.000Z',
			'2026-06-01T24:00:00.001Z',
			'2026-06-01T24:01Z',
			'2026-06-01T25:00Z',
			'2026-06-01T10:60Z',
			'2026-06-01T10:00:60Z',
			'today',
			'tomorrow',
			'+3d',
			'-3d',
			'3d',
			'xd',
			'+200000000d',
			'1780000000000',
			'-1',
			'9007199254740993',
			'8640000000000001',
			'',
			'soon',
		].map((text) => defer(text)),
		...['yesterday', '-3d', '2020-01-01', '0'].map(now),
		[['review', 'flags', '--now', '2028-01-01']],
	],
	values: [
		add('Karo: drinks tea', '--certainty', '0.5', '--topic', 'drinks', '--provenance', 'chat'),
		add('Karo: drinks tea', '--topic', ' '),
		add('Karo: drinks coffee', '--certainty', 'much'),
		add('Karo: drinks coffee', '--certainty', ''),
		add('Karo: drinks coffee', '--certainty', '2'),
		add('Karo: drinks coffee', '--allow-duplicate', '--topic='),
		[['belief', 'add', 'x', '--source', 'rumour', '--category', 'fact']],
		line('search tea --limit 1.5'),
		line('search tea --limit'),
		line('search tea --fts=maybe'),
		line('search tea --fts=false'),
		line('search tea --fts=true --json'),
		line('search tea --no-fts'),
		line('search tea --no-limit 3'),
		line('search tea --lim 3'),
		line('search tea --unknown 3'),
		line('search tea -x'),
		line('search tea extra'),
		[['search', '--', '--tea']],
		[['search', '-']],
		line('show 1 2 99'),
		line('show 1 2 --json --compact'),
		line('show 1 --quiet'),
		line('get one'),
		line('belief merge 1 2 --topic drinks'),
		line('belief merge 1 2'),
		line('belief correct 1 --claim'),
		[['belief', 'correct', '3', '--claim', 'Karo: drinks water', '--topic', 'water']],
		[['belief', 'correct', '4', '--claim', 'Karo: drinks water', '--certainty', '0.9']],
		line('show 5'),
		line('show 5 --json'),
		line('belief forget 5'),
		line('belief forget 5'),
		line('belief confirm 5'),
		line('--db'),
		line('--db --json tools'),
		line('--db= tools'),
		line('proximity dismiss 1 1'),
		line('review nonsense'),
		line('belief nonsense'),
		line('nonsense'),
		line('belief --help'),
		line('review --help'),
		line('proximity dismiss --help'),
		line('completions bash'),
		line('completions zsh'),
		line('completions fish'),
		line('completions tcsh'),
		line('version'),
		line('version --json'),
		line('--version --short'),
	],
	views: [
		add('Karo: drinks tea every morning', '--topic', 'drinks'),
		add('Karo: drinks tea every evening'),
		add('Müller: likes tea'),
		[['belief', 'add', 'Guess about tea', '--source', 'inferred', '--category', 'custom']],
		[['belief', 'add', 'Read about tea', '--source', 'distilled', '--category', 'procedure']],
		[['belief', 'add', 'Can make tea', '--source', 'observed', '--category', 'capability']],
		...['flags', 'status', 'log', 'trends', 'duplicates', 'list'].flatMap((view) => [
			line(`review ${view}`),
			line(`review ${view} --json`),
			line(`review ${view} --quiet`),
		]),
		line('review flags --now 2028-01-01'),
		line('review flags --now 2028-01-01 --quiet'),
		line('review flags --now 2028-01-01 --json'),
		line('review status --by-prefix'),
		line('review status --no-by-prefix'),
		line('review duplicates --cross-entity --limit 1'),
		line('review list --topic drinks'),
		line('review log --limit 2'),
		line('proximity dismiss 1 2'),
		line('review duplicates'),
		line('belief confirm 1'),
		[['belief', 'correct', '1', '--claim', 'Karo: drinks tea at noon']],
		[['belief', 'correct', '7', '--claim', 'Karo: drinks tea at night']],
		[['belief', 'correct', '8', '--claim', 'Karo: drinks tea at dawn']],
		line('review trends'),
		line('review trends --json'),
		line('review flags'),
		line('review log'),
		line('show 1 9'),
		line('search muller'),
		line('search müller tea'),
		line('search drnks'),
		line('search zebra'),
		line('search zebra --quiet'),
		line('alias add beverage tea'),
		line('alias list'),
		line('alias list --json'),
		line('search beverage'),
		line('alias remove beverage tea'),
		line('alias remove beverage tea'),
		line('alias'),
		line('belief retire 2'),
		line('belief retire 2'),
	],
	imports: [
		[['belief', 'import', '[{"claim":"a tea","source":"explicit","category":"fact"}]']],
		[
			['belief', 'import', '@-'],
			'[{"claim":"a tea","source":"explicit","category":"fact"},{"claim":"b tea","source":"observed","category":"preference","provenance":"mail"}]',
		],
		[['belief', 'import', '-'], '[]'],
		[['belief', 'import', '@']],
		[['belief', 'import', '@@x']],
		[['belief', 'import', '@missing.json']],
		[['belief', 'import', 'missing.json']],
		[['belief', 'import', '{"claim":"a"}']],
		[['belief', 'import', '[1]']],
		[['belief', 'import', '[{"claim":"c"}]']],
		[['belief', 'import', '[{"claim":"c","source":"explicit","category":"fact","provenance":5}]']],
		[
			[
				'belief',
				'import',
				'[{"claim":"c","source":"explicit","category":"fact","allowDuplicate":"yes"}]',
			],
		],
		[
			[
				'belief',
				'import',
				'[{"claim":"c","source":"explicit","category":"fact","__proto__":{"x":1}}]',
				'--dry-run',
			],
		],
		[
			[
				'belief',
				'import',
				'[{"claim":"a tea","source":"explicit","category":"fact"},{"claim":"d","source":"explicit","category":"fact"}]',
				'--quiet',
			],
		],
		[['belief', 'import', '[{"claim":"e","source":"explicit","category":"fact"}]', '--json']],
		line('review log --quiet'),
	],
	tools: [
		line('tools'),
		line('tools --json'),
		line('describe revise_belief'),
		line('describe revise_belief --json'),
		line('describe'),
		line('describe nothing'),
		line('skill'),
		line('skill list'),
		line('skill nothing'),
		line('skill show'),
		line('skill --json'),
		call('remember_belief', { claim: 'Tea is hot', source: 'explicit', category: 'fact' }),
		[['call', 'remember_belief', '{']],
		[['call', 'remember_belief', '{}', '{}']],
		[
			['call', 'remember_belief', '-'],
			'{"claim":"Tea is wet","source":"explicit","category":"fact"}',
		],
		[['call', 'remember_belief'], '{"claim":5}'],
		[['call', 'nothing', '{}']],
		call('inspect_codex_item', { beliefId: 1, unknown: true }),
		call('inspect_codex_item', { beliefId: 99 }),
		call('inspect_codex_item', { beliefId: null }),
		call('revise_belief', { action: 'defer', beliefId: 1 }),
		call('revise_belief', { action: 'correct', beliefId: 1 }),
		call('revise_belief', { action: 'merge', beliefIds: [1] }),
		call('revise_belief', { action: 'merge', beliefIds: [1, 'x'] }),
		call('revise_belief', { action: 'dance' }),
		call('search_codex', { query: '"unfinished', fts: true }),
		call('search_codex', { query: '"Tea is"' }),
		call('search_codex', { query: ' ' }),
		call('search_codex', { query: 'tea', limit: 0, minScore: 5 }),
		line('search-codex --query tea --limit 1 --compact'),
		line('search_codex --query=tea --fts'),
		line('search_codex --query tea --fts maybe'),
		line('search_codex --query tea --fts false'),
		line('search_codex --query'),
		line('search_codex --nothing 1'),
		line('search_codex tea'),
		line('revise_belief --action merge --belief-ids 1 --belief-ids 2'),
		line('revise_belief --action merge --belief-ids [1,2]'),
		line('revise_belief --action confirm --belief-id x --json'),
		line('retire_belief --belief-id 1'),
		line('--help'),
		line('--db'),
	],
	corners: [
		line('skill --help'),
		line('nonsense --help'),
		line('alias dance'),
		line('alias add x'),
		line('alias --help'),
		line('--db -V'),
		line('call search_codex {} --db'),
		line('migrate now'),
		line('migrate --help'),
		line('skill --list'),
		line('skill review-flags-batch'),
		line('skill review-flags-batch more'),
		line('--db=other.db tools --json --compact'),
		line('--db=other.db search tea'),
		line('--db=--json search tea'),
		line('search tea --limit --json'),
		line('search tea --db'),
		line('search tea -V'),
		line('search tea --'),
		line('help'),
		line('-h'),
		add('...'),
		add('Karo: drinks tea'),
		add('Karo: drinks tea'),
		add('karo: DRINKS tea!'),
		[['belief', 'correct', '2', '--claim', 'Karo: drinks tea']],
		[['belief', 'correct', '2', '--claim', 'Karo: drinks tea', '--topic', ' ']],
		line('belief correct 2 --claim --topic x'),
		line('belief merge --belief-ids 1 --belief-ids 2'),
		line('show 1 2 3'),
		line('search ...'),
		line('search :'),
		line('review list --topic drinks --topic food'),
		call('revise_belief', { action: 'confirm', beliefId: 1, claim: 'x' }),
		call('revise_belief', { action: 'defer', beliefId: 1, deferredUntil: 1 }),
		call('dismiss_proximity', { beliefA: 1, beliefB: 1 }),
		call('dismiss_proximity', { beliefA: 1, beliefB: 99 }),
		call('import_beliefs', { input: 'x' }),
		call('import_beliefs', { input: [] }),
		call('import_beliefs', {}),
		line('import_beliefs --input []'),
		line('import_beliefs --input {'),
		line('remember_belief --claim x --source explicit --category fact --certainty much'),
		line('--db :memory: search tea'),
		line('--db :memory: belief add x --source explicit --category fact'),
		[
			['--db', ':memory:', 'mcp'],
			['remember_belief', 'search_codex', 'remember_belief', 'review_codex']
				.map((name, id) =>
					JSON.stringify(
						request(id, 'tools/call', {
							name,
							arguments: [
								{ claim: 'Tea is hot', source: 'explicit', category: 'fact' },
								{ query: 'tea' },
								{ claim: 'Tea is hot', source: 'explicit', category: 'fact' },
								{ view: 'status' },
							][id],
							_meta: meta,
						}),
					),
				)
				.join('\n'),
		],
	],
	server: [
		mcp(
			request(1, 'initialize', {
				protocolVersion: '2025-11-25',
				capabilities: {},
				clientInfo: { name: 'test', version: '1' },
			}),
			{ jsonrpc: '2.0', method: 'notifications/initialized' },
			request(2, 'tools/list'),
			request('three', 'tools/call', {
				name: 'remember_belief',
				arguments: { claim: 'Tea is hot', source: 'explicit', category: 'fact' },
			}),
			request(4, 'tools/call', { name: 'search_codex', arguments: { query: 'tea' } }),
			request(5, 'tools/call', { name: 'search_codex', arguments: { query: 5 } }),
			request(6, 'tools/call', { name: 'nothing', arguments: {} }),
			request(7, 'tools/call', 'text'),
			request(8, 'tools/call', []),
			request(null, 'ping'),
			request(1.5, 'ping'),
			request({}, 'ping'),
			request(9, 'nothing'),
			{ id: 10, method: 'ping' },
			{ jsonrpc: '1.0', id: 11, method: 'ping' },
			{ jsonrpc: '2.0', id: 12 },
			'[]',
			'null',
			'{',
			'',
		),
		mcp(
			request(1, 'server/discover'),
			request(2, 'server/discover', {}),
			request(3, 'tools/list'),
			request(4, 'tools/call', { name: 'search_codex', arguments: { query: 'tea' }, _meta: meta }),
			request(5, 'tools/call', {
				name: 'review_codex',
				arguments: { view: 'status' },
				_meta: meta,
			}),
			request(6, 'server/discover', {
				_meta: { ...meta, 'io.modelcontextprotocol/protocolVersion': '1999-01-01' },
			}),
		),
	],
};

/** Runs one session on a database of its own; an hour passes with every step. */
export async function play(name: string): Promise<CliResult[]> {
	const directory = realpathSync(mkdtempSync(join(tmpdir(), 'codex-recorded-')));
	const results: CliResult[] = [];
	const scrub = (text: string) =>
		text
			.replaceAll(directory, '<directory>')
			.replace(/\((?:npm|binary, [\w-]+|library)\)/g, '(<variant>)')
			.replace(/"variant":"\w+","target":(?:"[\w-]+"|null)/g, '<variant>')
			.replaceAll(/(ghostpaw-codex |"version": ?")\d+\.\d+\.\d+/g, '$1<version>')
			.replace(/^\d+\.\d+\.\d+$/m, '<version>');
	try {
		for (const [index, [args, input = '']] of (sessions[name] ?? []).entries()) {
			const { code, out, err } = await runCli(args, {
				input,
				cwd: directory,
				now: 1_780_000_000_000 + index * 3_600_000,
				env: {
					TZ: 'Europe/Berlin',
					LC_ALL: 'en_US.UTF-8',
					GHOSTPAW_CODEX_DB: join(directory, 'codex.db'),
					GHOSTPAW_OUTPUT: undefined,
					GHOSTPAW_QUIET: undefined,
				},
			});
			results.push({ code, out: scrub(out), err: scrub(err) });
		}
	} finally {
		rmSync(directory, { recursive: true, force: true });
	}
	return results;
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
	const names = Object.keys(sessions);
	const recorded = await Promise.all(names.map(play));
	const file = fileURLToPath(new URL('./recorded_cli.json', import.meta.url));
	writeFileSync(
		file,
		`${JSON.stringify(Object.fromEntries(names.map((name, index) => [name, recorded[index]])), null, '\t')}\n`,
	);
}
