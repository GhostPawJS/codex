import { deepStrictEqual, strictEqual } from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { it } from 'node:test';
import { initCodexTables, remember } from '../support/api.ts';
import { currentVectors } from '../support/core.ts';

it('keeps cached vectors equivalent across inserts, updates, deletes, rollback and external commits', () => {
	const dir = mkdtempSync(join(tmpdir(), 'codex-vectors-'));
	const db = new DatabaseSync(join(dir, 'test.db'));
	const other = new DatabaseSync(join(dir, 'test.db'));
	try {
		db.exec('PRAGMA journal_mode=WAL');
		initCodexTables(db);
		const add = () => remember(db, { claim: 'Jasmine tea', source: 'explicit', category: 'fact' });
		const contents = ({ ids, vectors, norms }: ReturnType<typeof currentVectors>) => ({
			ids,
			vectors,
			norms,
		});
		const compare = () => {
			// An object without a past remembers nothing.
			const portable = { prepare: db.prepare.bind(db), exec: db.exec.bind(db), close: () => {} };
			deepStrictEqual(contents(currentVectors(db)), contents(currentVectors(portable)));
		};
		add();
		const cached = currentVectors(db);
		strictEqual(currentVectors(db), cached);
		add();
		strictEqual(currentVectors(db), cached);
		compare();
		db.exec('UPDATE beliefs SET embedding = zeroblob(1024) WHERE id = 2');
		compare();
		db.exec('BEGIN; UPDATE beliefs SET superseded_by = id WHERE id = 2');
		compare();
		db.exec('ROLLBACK');
		compare();
		other.exec('UPDATE beliefs SET superseded_by = id WHERE id = 2');
		compare();
		other.exec('DELETE FROM beliefs WHERE id = 2');
		compare();
		add();
		compare();
	} finally {
		other.close();
		db.close();
		rmSync(dir, { recursive: true, force: true });
	}
});
