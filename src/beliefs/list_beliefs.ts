import type { CodexDb } from '../database.ts';
import { resolveNow } from '../resolve_now.ts';
import { mapBeliefRow } from './map_belief_row.ts';
import type { BeliefRecord, BeliefRow } from './types.ts';

/** List active beliefs by id with an optional exact topic filter. */
export function listBeliefs(
	db: CodexDb,
	options: { topic?: string; limit?: number; now?: number } = {},
): BeliefRecord[] {
	const topics = options.topic === undefined ? [] : [options.topic];
	const rows = db
		.prepare(
			`SELECT * FROM beliefs WHERE superseded_by IS NULL ${topics.length ? 'AND topic = ?' : ''} ORDER BY id LIMIT ?`,
		)
		.all<BeliefRow>(...topics, options.limit ?? 20);
	const now = resolveNow(options.now);
	return rows.map((row) => mapBeliefRow(row, now));
}
