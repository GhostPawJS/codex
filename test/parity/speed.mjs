// Times every hot path of two builds side by side, call by call in turns, so that both see the same
// machine. CPU time leaves out what other programs take; the wall clock is shown beside it.
//   node test/parity/speed.mjs <candidate dist> <reference dist> [beliefs] [rounds]
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { performance } from 'node:perf_hooks';
import { DatabaseSync } from 'node:sqlite';
import { pathToFileURL } from 'node:url';
import { createServer, hotPaths, seedClaim } from '../../scripts/guard/config.mjs';

const [candidate, reference, beliefs = '10000', rounds = '15'] = process.argv.slice(2);
const folder = mkdtempSync(join(tmpdir(), 'codex-speed-'));

async function prepare(name, directory) {
	const load = (file) => import(pathToFileURL(resolve(directory, file)));
	const [api, mcp] = [await load('index.js'), await load('mcp.js')];
	const path = join(folder, `${name}.db`);
	const db = new DatabaseSync(path);
	db.exec('PRAGMA journal_mode=WAL; PRAGMA synchronous=OFF');
	api.initCodexTables(db);
	let state = 42;
	const random = () => {
		state = (Math.imul(state, 1664525) + 1013904223) >>> 0;
		return state / 4294967296;
	};
	for (let i = 0; i < Number(beliefs); i++)
		api.write.remember(db, seedClaim(i, random), { skipProximity: true });
	const reader = new DatabaseSync(path);
	reader.exec('PRAGMA query_only=ON');
	return {
		...hotPaths(api, db, createServer(mcp, db)),
		'recall, one word': () => api.read.recall(db, 'solar'),
		'recall, no match': () => api.read.recall(db, 'zebra quantum'),
		'recall, ten words': () =>
			api.read.recall(db, 'who schedules database backups and release planning every 12 days'),
		getBeliefDetail: () => api.read.getBeliefDetail(db, 77),
		'proximity, query_only': () => api.read.listBeliefProximity(reader, 77),
		listLog: () => api.read.listLog(db),
		listFlags: () => api.read.listFlags(db),
		getStatus: () => api.read.getStatus(db),
		getTrends: () => api.read.getTrends(db),
		confirmBelief: (i) => api.write.confirmBelief(db, 100 + i),
		forgetBelief: (i) => api.write.forgetBelief(db, 500 + i),
		correctBelief: (i) =>
			api.write.correctBelief(db, 1000 + i, { claim: `Corrected claim ${i} about solar power` }),
		initCodexTables: () => api.initCodexTables(db),
	};
}

const median = (samples) => samples.sort((a, b) => a - b)[samples.length >> 1];
const round = (value) => Number(value.toFixed(2));
try {
	const sides = [await prepare('new', candidate), await prepare('old', reference)];
	const rows = {};
	for (const operation of Object.keys(sides[0])) {
		const cpu = [[], []];
		const wall = [[], []];
		for (let i = 0; i < Number(rounds) + 3; i++)
			for (const side of i % 2 ? [0, 1] : [1, 0]) {
				const [before, start] = [process.cpuUsage(), performance.now()];
				await sides[side][operation](i);
				const used = process.cpuUsage(before);
				// The first calls prepare statements and warm up.
				if (i < 3) continue;
				wall[side].push(performance.now() - start);
				cpu[side].push((used.user + used.system) / 1000);
			}
		const [now, then] = cpu.map(median);
		rows[operation] = {
			'new CPU ms': round(now),
			'old CPU ms': round(then),
			'times faster': Number((then / now).toFixed(1)),
			'new wall ms': round(median(wall[0])),
			'old wall ms': round(median(wall[1])),
		};
	}
	console.table(rows);
} finally {
	rmSync(folder, { recursive: true, force: true });
}
