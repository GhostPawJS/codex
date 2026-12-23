// Sends the same MCP conversation to two servers and compares every reply line.
// A native candidate needs FROZEN_CLOCK, see cli.mjs.
// Usage: node test/parity/mcp.mjs <candidate> <reference.js>
import { spawnSync } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';

const [candidate, reference] = process.argv.slice(2, 4).map((path) => resolve(path));
const frozen = new URL('./frozen_clock.mjs', import.meta.url).pathname;
const meta = {
	'io.modelcontextprotocol/protocolVersion': '2026-07-28',
	'io.modelcontextprotocol/clientCapabilities': {},
};
const request = (method, params, id = 1) =>
	JSON.stringify({ jsonrpc: '2.0', id, method, ...(params === undefined ? {} : { params }) });
const call = (name, args, extra = {}) =>
	request('tools/call', { name, ...(args === undefined ? {} : { arguments: args }), ...extra });
const add = (claim, more = {}) =>
	call('remember_belief', { claim, source: 'explicit', category: 'fact', ...more });
const before = [
	request('tools/list'),
	request('ping'),
	request('initialize', { protocolVersion: 'x' }),
	'nope',
	'',
	'[]',
	'1',
	'{}',
	'{"jsonrpc":"2.0","method":"x"}',
	'{"jsonrpc":"2.0","id":{},"method":"x"}',
	'{"jsonrpc":"2.0","id":null,"method":"ping"}',
	request('ping', []),
	request('ping', 5),
];
const calls = [
	add('Deploys go out on Tuesdays.'),
	add('deploys go out on tuesdays'),
	add('Deploys go out on Wednesdays.', { certainty: 0.4, provenance: 'é' }),
	add('Maria: likes tea \ud83d\ude00'),
	add(''),
	add('x', { certainty: 3 }),
	add('x', { topic: ' ' }),
	add('x', { source: 'zz' }),
	call('search_codex', { query: 'deploy' }),
	call('search_codex', { query: 'zzz' }),
	call('search_codex', {}),
	call('search_codex'),
	call('search_codex', null),
	call('search_codex', { query: 'tuesday', limit: 1, extra: [1, { a: undefined }] }),
	call('search_codex', { query: '"', fts: true }),
	call('inspect_codex_item', { beliefId: 1 }),
	call('inspect_codex_item', { beliefId: 77 }),
	call('inspect_codex_item', { beliefId: '1' }),
	call('review_codex', { view: 'flags' }),
	call('review_codex', { view: 'status', byPrefix: true }),
	call('review_codex', { view: 'log' }),
	call('review_codex', { view: 'trends' }),
	call('review_codex', { view: 'duplicates', crossEntity: true }),
	call('review_codex', { view: 'list', limit: 2 }),
	call('review_codex', { view: 'flags', now: 1990000000000 }),
	call('revise_belief', { action: 'confirm', beliefId: 1 }),
	call('revise_belief', { action: 'correct', beliefId: 1, claim: 'Deploys go out daily.' }),
	call('revise_belief', { action: 'confirm', beliefId: 1 }),
	call('revise_belief', { action: 'merge', beliefIds: [2, 3], claim: 'merged' }),
	call('revise_belief', { action: 'merge', beliefIds: [2, 2] }),
	call('revise_belief', { action: 'defer', beliefId: 3, deferredUntil: 1990000000000 }),
	call('revise_belief', { action: 'forget', beliefId: 4 }),
	call('revise_belief', { action: 'confirm' }),
	call('dismiss_proximity', { beliefA: 2, beliefB: 1 }),
	call('dismiss_proximity', { beliefA: 2, beliefB: 2 }),
	call('retire_belief', { beliefId: 4 }),
	call('retire_belief', { beliefId: 400 }),
	call('import_beliefs', {
		items: [
			{ claim: 'a b c', source: 'explicit', category: 'fact' },
			{ claim: 'A b C', source: 'observed', category: 'fact' },
		],
	}),
	call('import_beliefs', { items: [{ claim: 5 }] }),
	call('import_beliefs', {
		input: '{"claim":"q","source":"explicit","category":"fact"}',
		dryRun: true,
	}),
	call('import_beliefs', { input: '[' }),
	call('import_beliefs', { items: [], input: '' }),
	call('nope', {}),
	request('tools/call', {}),
	request('tools/call'),
	request('resources/list'),
	request('ping', {}, 'text'),
	request('ping', {}, 1.5),
	call('search_codex', { query: 'deploy' }, { _meta: meta }),
	request('tools/list', { _meta: meta }),
	request('server/discover', { _meta: meta }),
	request('server/discover'),
	request('initialize', { _meta: meta }),
	request('ping', { _meta: { ...meta, 'io.modelcontextprotocol/protocolVersion': '1999' } }),
	request('ping', { _meta: { 'io.modelcontextprotocol/protocolVersion': '2025-06-18' } }),
	request('ping', { _meta: { 'io.modelcontextprotocol/protocolVersion': 5 } }),
];
let failures = 0;
let total = 0;
for (const [label, db] of [
	['file', ['--db', 'x/codex.db']],
	['memory', ['--db', ':memory:']],
]) {
	const lines = [...before, ...calls].join('\n');
	const [a, b] = [candidate, reference].map((file) => {
		const cwd = mkdtempSync(join(tmpdir(), 'codex-mcp-'));
		const [bin, args] = file.endsWith('.js')
			? [process.execPath, ['--import', frozen, file]]
			: [file, []];
		const result = spawnSync(bin, [...args, ...db, 'mcp'], {
			cwd,
			input: lines,
			encoding: 'utf8',
			env: {
				PATH: process.env.PATH,
				HOME: cwd,
				TZ: 'UTC',
				CODEX_TEST_NOW: '1780000000000',
				DYLD_INSERT_LIBRARIES: process.env.FROZEN_CLOCK ?? '',
				LD_PRELOAD: process.env.FROZEN_CLOCK ?? '',
			},
		});
		rmSync(cwd, { recursive: true });
		return { lines: result.stdout.split('\n'), stderr: result.stderr, status: result.status };
	});
	total += b.lines.length;
	for (let index = 0; index < Math.max(a.lines.length, b.lines.length); index++) {
		if (a.lines[index] === b.lines[index]) continue;
		if (++failures > 8) break;
		const [x, y] = [a.lines[index] ?? '', b.lines[index] ?? ''];
		let at = 0;
		while (x[at] === y[at]) at++;
		console.log(
			`✗ ${label} line ${index} at ${at}\n  new: ${x.slice(Math.max(0, at - 80), at + 160)}\n  old: ${y.slice(Math.max(0, at - 80), at + 160)}`,
		);
	}
	if (a.stderr !== b.stderr || a.status !== b.status) {
		failures++;
		console.log(
			`✗ ${label} stderr/status\n  new: ${a.status} ${a.stderr}\n  old: ${b.status} ${b.stderr}`,
		);
	}
}
console.log(`${total} replies, ${failures} differences`);
process.exitCode = failures ? 1 : 0;
