// Times every hot path of the native library, the npm build and a reference build side by side, call
// by call in turns, so that all see the same machine. CPU time leaves out what other programs take.
//   opam exec -- dune build ./test/speed.exe
//   node test/parity/speed.mjs <candidate dist> <reference dist> [beliefs] [rounds] [name filter]
import { spawn } from 'node:child_process';
import { copyFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { performance } from 'node:perf_hooks';
import { createInterface } from 'node:readline';
import { DatabaseSync } from 'node:sqlite';
import { pathToFileURL } from 'node:url';
import { createServer, hotPaths, seedClaim } from '../../scripts/guard/config.mjs';

const [candidate, reference, beliefs = '10000', rounds = '15', filter = ''] = process.argv.slice(2);
const folder = mkdtempSync(join(tmpdir(), 'codex-speed-'));
const fact = { source: 'explicit', category: 'fact' };
const load = (directory, file) => import(pathToFileURL(resolve(directory, file)));

// What the candidate adds to a database, which the reference must not profit from.
const added = ['beliefs_foreign_idx', 'beliefs_review_idx', 'beliefs_claim_idx'];

/** One database for all, written by the candidate. */
async function seed(path) {
	const api = await load(candidate, 'index.js');
	const db = new DatabaseSync(path);
	api.initCodexTables(db);
	let state = 42;
	const random = () => {
		state = (Math.imul(state, 1664525) + 1013904223) >>> 0;
		return state / 4294967296;
	};
	const claims = Array.from({ length: Number(beliefs) }, (_, index) => seedClaim(index, random));
	api.write.importBeliefs(db, claims);
	db.close();
}

async function node(directory, path) {
	const [api, mcp] = [await load(directory, 'index.js'), await load(directory, 'mcp.js')];
	const db = new DatabaseSync(path);
	db.exec('PRAGMA journal_mode=WAL; PRAGMA synchronous=OFF');
	const other = new DatabaseSync(path);
	other.exec('PRAGMA synchronous=OFF');
	const known = db
		.prepare('SELECT claim FROM beliefs WHERE id = (SELECT MAX(id) / 2 FROM beliefs)')
		.get().claim;
	const operations = {
		...hotPaths(api, db, createServer(mcp, db)),
		'recall, one word': () => api.read.recall(db, 'solar'),
		'recall, no match': () => api.read.recall(db, 'zebra quantum'),
		'recall, ten words': () =>
			api.read.recall(db, 'who schedules database backups and release planning every 12 days'),
		getBeliefDetail: () => api.read.getBeliefDetail(db, 77),
		listLog: () => api.read.listLog(db),
		listFlags: () => api.read.listFlags(db),
		getStatus: () => api.read.getStatus(db),
		getTrends: () => api.read.getTrends(db),
		// Whatever a connection keeps in memory starts anew here.
		'new connection, 3 × near': () => {
			const fresh = new DatabaseSync(path);
			for (const id of [5, 6, 7]) api.read.listBeliefProximity(fresh, id);
			fresh.close();
		},
		'foreign write, 1 × near': () => {
			other.exec('UPDATE beliefs SET evidence = evidence + 1 WHERE id = 9');
			api.read.listBeliefProximity(db, 5);
		},
		'foreign write, 3 × near': () => {
			other.exec('UPDATE beliefs SET evidence = evidence + 1 WHERE id = 9');
			for (const id of [5, 6, 7]) api.read.listBeliefProximity(db, id);
		},
		duplicates: () =>
			api.tools.reviewCodexToolHandler(db, { view: 'duplicates', crossEntity: true }),
		confirmBelief: (i) => api.write.confirmBelief(db, 100 + i),
		forgetBelief: (i) => api.write.forgetBelief(db, 500 + i),
		correctBelief: (i) =>
			api.write.correctBelief(db, 1000 + i, { claim: `Corrected claim ${i} about solar power` }),
		'remember a known claim': () => api.write.remember(db, { claim: known, ...fact }),
		'import of 500': (i) =>
			api.write.importBeliefs(
				db,
				Array.from({ length: 500 }, (_, k) => ({
					claim: `Batch ${i} holds item ${k} for Aya`,
					...fact,
				})),
			),
		initCodexTables: () => api.initCodexTables(db),
	};
	return {
		names: Object.keys(operations),
		async time(name, i) {
			const [before, start] = [process.cpuUsage(), performance.now()];
			await operations[name](i);
			const used = process.cpuUsage(before);
			return [(used.user + used.system) / 1000, performance.now() - start];
		},
		close: () => {
			other.close();
			db.close();
		},
	};
}

function native(path) {
	const program = new URL('../../_build/default/test/speed.exe', import.meta.url).pathname;
	const child = spawn(program, [path], { stdio: ['pipe', 'pipe', 'inherit'] });
	const lines = createInterface({ input: child.stdout })[Symbol.asyncIterator]();
	return {
		async time(name, i) {
			child.stdin.write(`${name} ${i}\n`);
			const { value, done } = await lines.next();
			if (done) throw new Error(`native ${name} failed`);
			return value.split(' ').map(Number);
		},
		close: () => child.stdin.end(),
	};
}

const median = (samples) => samples.sort((a, b) => a - b)[samples.length >> 1];
const round = (value) => Number(value.toPrecision(3));
try {
	const paths = ['native', 'npm', 'reference'].map((name) => join(folder, `${name}.db`));
	await seed(paths[0]);
	for (const path of paths.slice(1)) copyFileSync(paths[0], path);
	const old = new DatabaseSync(paths[2]);
	for (const index of added) old.exec(`DROP INDEX IF EXISTS ${index}`);
	old.close();
	const sides = [
		native(paths[0]),
		await node(candidate, paths[1]),
		await node(reference, paths[2]),
	];
	const rows = {};
	// Reviewing duplicates took 0.8.0 minutes at 10,000 beliefs.
	const names = sides[1].names.filter(
		(name) => name.includes(filter) && (name !== 'duplicates' || beliefs <= 2000),
	);
	for (const name of names) {
		const samples = sides.map(() => ({ cpu: [], wall: [] }));
		const start = performance.now();
		// The first calls prepare statements and warm up. An operation that takes seconds in one of
		// the builds is measured less often, and says so.
		for (let i = 0; i < Number(rounds) + 3; i++) {
			const isMeasured = samples.every(({ cpu }) => cpu.length > 0);
			if (isMeasured && performance.now() - start > 4000) break;
			for (let turn = 0; turn < sides.length; turn++) {
				const side = (i + turn) % sides.length;
				const [cpu, wall] = await sides[side].time(name, i);
				if (i < 3 && performance.now() - start < 2000) continue;
				samples[side].cpu.push(cpu);
				samples[side].wall.push(wall);
			}
		}
		const [a, b, c] = samples.map(({ cpu }) => median(cpu));
		const saved = (time) => `${(100 * (1 - time / c)).toFixed(1)}%`;
		rows[name] = {
			'reference ms': round(c),
			'npm ms': round(b),
			'native ms': round(a),
			'npm saves': saved(b),
			'native saves': saved(a),
			'npm ×': round(c / b),
			'native ×': round(c / a),
			'wall ref/npm/native': samples
				.map(({ wall }) => round(median(wall)))
				.reverse()
				.join(' / '),
			samples: samples[0].cpu.length,
		};
	}
	console.table(rows);
	for (const side of sides) side.close();
} finally {
	rmSync(folder, { recursive: true, force: true });
}
