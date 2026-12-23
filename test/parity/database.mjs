// Logical content of a database: schema, every table in rowid order, and the search index terms.
import { DatabaseSync } from 'node:sqlite';

export function dump(path) {
	const db = new DatabaseSync(path, { readOnly: true });
	try {
		const all = (sql) =>
			db
				.prepare(sql)
				.all()
				.map((row) =>
					Object.values(row).map((value) =>
						value instanceof Uint8Array ? Buffer.from(value).toString('hex') : value,
					),
				);
		return {
			schema: all(
				// Releases up to 0.8.0 do not have the last one.
				"SELECT type, name, sql FROM sqlite_master WHERE name NOT LIKE 'beliefs_fts_%' AND name NOT IN ('beliefs_foreign_idx', 'beliefs_review_idx', 'beliefs_claim_idx') ORDER BY name",
			),
			columns: all('PRAGMA table_info(beliefs)'),
			beliefs: all('SELECT * FROM beliefs ORDER BY id'),
			types: all(
				'SELECT typeof(created_at), typeof(verified_at), typeof(deferred_until), typeof(certainty), typeof(superseded_by) FROM beliefs ORDER BY id',
			),
			dismissals: all('SELECT *, typeof(resurface_after) FROM dismissals ORDER BY 1, 2'),
			aliases: all('SELECT *, typeof(created_at) FROM query_aliases ORDER BY 1, 2'),
			indexed: all(
				"SELECT rowid, rank FROM beliefs_fts WHERE beliefs_fts MATCH 'a* OR d* OR t* OR c*' ORDER BY rowid",
			),
			integrity: all('PRAGMA integrity_check'),
		};
	} finally {
		db.close();
	}
}

/** Names of the parts that differ. */
export function differences(left, right) {
	const [a, b] = [dump(left), dump(right)];
	return Object.keys(a)
		.filter((part) => JSON.stringify(a[part]) !== JSON.stringify(b[part]))
		.map((part) => {
			const at = a[part].findIndex(
				(row, index) => JSON.stringify(row) !== JSON.stringify(b[part][index]),
			);
			return `${part}[${at}] of ${a[part].length}/${b[part].length}:\n  new: ${JSON.stringify(a[part][at])?.slice(0, 500)}\n  old: ${JSON.stringify(b[part][at])?.slice(0, 500)}`;
		});
}
