// Upgrades identical legacy databases with both CLIs and compares output and resulting content.
// A native candidate needs FROZEN_CLOCK, see cli.mjs.
// Usage: node --experimental-strip-types test/parity/migrate.mjs <candidate> <reference.js>
import { spawnSync } from 'node:child_process';
import { copyFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { differences } from './database.mjs';

const [candidate, reference] = process.argv.slice(2, 4).map((path) => resolve(path));
const root = mkdtempSync(join(tmpdir(), 'codex-migrate-'));
const base = `CREATE TABLE beliefs (id INTEGER PRIMARY KEY, claim TEXT NOT NULL, claim_normalized TEXT NOT NULL, certainty REAL NOT NULL, evidence INTEGER NOT NULL, source TEXT NOT NULL, category TEXT NOT NULL, created_at INTEGER NOT NULL, verified_at INTEGER NOT NULL, superseded_by INTEGER REFERENCES beliefs(id), provenance TEXT, deferred_until INTEGER, embedding BLOB NOT NULL, embedding_norm REAL NOT NULL, embedding_dim INTEGER NOT NULL, embedding_version TEXT NOT NULL)`;
const fts = `CREATE VIRTUAL TABLE beliefs_fts USING fts5(claim, content='beliefs', content_rowid='id', tokenize='porter unicode61');
CREATE TRIGGER beliefs_ai AFTER INSERT ON beliefs BEGIN INSERT INTO beliefs_fts(rowid,claim) VALUES(new.id,new.claim); END;
CREATE TRIGGER beliefs_ad AFTER DELETE ON beliefs BEGIN INSERT INTO beliefs_fts(beliefs_fts,rowid,claim) VALUES('delete',old.id,old.claim); END;
CREATE TRIGGER beliefs_au AFTER UPDATE ON beliefs BEGIN INSERT INTO beliefs_fts(beliefs_fts,rowid,claim) VALUES('delete',old.id,old.claim); INSERT INTO beliefs_fts(rowid,claim) VALUES(new.id,new.claim); END;`;
const rows = [
	['Deploys go out on Tuesdays', null, 'chat:1', 1],
	['deploys go out on tuesdays!', null, 'mail', 3],
	['Tea is nice', 4, 'x', 1],
	['Tea is great', null, null, 2],
	['Coffee', 6, 'y', 1],
	['coffee  ', null, 'y', 1],
	['coffee', null, 'z', 4],
	['Gone', 8, null, 1],
];
const shapes = {
	empty: [],
	bare: [base],
	search: [base, fts],
	reason: [`${base.slice(0, -1)}, superseded_reason TEXT)`, fts],
	topic: [`${base.slice(0, -1)}, superseded_reason TEXT, topic TEXT)`, fts],
	foreign: ['CREATE TABLE notes (id INTEGER)', 'INSERT INTO notes VALUES (1)'],
};
const frozen = new URL('./frozen_clock.mjs', import.meta.url).pathname;
let failures = 0;
let total = 0;
for (const [shape, statements] of Object.entries(shapes)) {
	const source = join(root, `${shape}.db`);
	const db = new DatabaseSync(source);
	db.exec('PRAGMA foreign_keys=OFF');
	for (const sql of statements) db.exec(sql);
	if (statements[0]?.includes('beliefs')) {
		const insert = db.prepare(
			"INSERT INTO beliefs (claim, claim_normalized, certainty, evidence, source, category, created_at, verified_at, superseded_by, provenance, embedding, embedding_norm, embedding_dim, embedding_version) VALUES (?, ?, 0.9, ?, 'explicit', 'fact', 1, 2, ?, ?, x'0000803f', 1, 1, 'old')",
		);
		for (const [claim, next, provenance, evidence] of rows)
			insert.run(
				claim,
				claim
					.toLowerCase()
					.replace(/[^a-z0-9]+/g, ' ')
					.trim(),
				evidence,
				next,
				provenance,
			);
	} else db.exec('PRAGMA user_version=1');
	db.close();
	const reads = [
		['search', 'tea'],
		['review', 'log', '--json'],
		['alias', 'list'],
	];
	for (const upgrade of [
		[['migrate']],
		[['migrate', '--json']],
		[['belief', 'add', 'New tea', '--source', 'explicit', '--category', 'fact']],
	]) {
		total++;
		const [a, b] = [candidate, reference].map((file, side) => {
			const path = join(root, `${side}.db`);
			for (const suffix of ['', '-wal', '-shm']) rmSync(path + suffix, { force: true });
			copyFileSync(source, path);
			const log = [];
			for (const args of [...reads, ...upgrade, ...reads, ['migrate']]) {
				const [bin, prefix] = file.endsWith('.js')
					? [process.execPath, ['--import', frozen, file]]
					: [file, []];
				const { stdout, stderr, status } = spawnSync(bin, [...prefix, '--db', path, ...args], {
					encoding: 'utf8',
					input: '',
					env: {
						PATH: process.env.PATH,
						HOME: root,
						TZ: 'UTC',
						CODEX_TEST_NOW: '1780000000000',
						DYLD_INSERT_LIBRARIES: process.env.FROZEN_CLOCK ?? '',
						LD_PRELOAD: process.env.FROZEN_CLOCK ?? '',
					},
				});
				// Two more indexes than up to 0.8.0 make for another schema version.
				const said = `${stdout}${stderr}`
					.replaceAll(path, '<db>')
					.replace(/(upgraded \(\d+ -> )\d+/, '$1<version>')
					.replace(/"after":\d+/, '"after":"<version>"');
				log.push(`${args.join(' ')} -> ${status}\n${said}`);
			}
			return { path, log };
		});
		const problems = a.log
			.flatMap((entry, index) =>
				entry === b.log[index] ? [] : [`output\n  new: ${entry}\n  old: ${b.log[index]}`],
			)
			.concat(differences(a.path, b.path));
		if (problems.length) {
			failures++;
			console.log(`✗ ${shape} ${upgrade[0].join(' ')}\n${problems.slice(0, 3).join('\n')}`);
		}
	}
}
rmSync(root, { recursive: true });
console.log(`${total} migrations, ${failures} differ`);
process.exitCode = failures ? 1 : 0;
