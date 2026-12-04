import type { CodexDb } from '../database.ts';
import { mapBeliefRow } from './map_belief_row.ts';
import type { BeliefRow } from './types.ts';

/** Load a belief regardless of its active or superseded state. */
export function getBeliefRow(db: CodexDb, id: number): BeliefRow | undefined {
	return db.prepare('SELECT * FROM beliefs WHERE id = ?').get<BeliefRow>(id);
}

export function reloadBelief(db: CodexDb, id: number, now: number, action: string) {
	const row = getBeliefRow(db, id);
	if (!row) throw new Error(`${action} belief could not be reloaded.`);
	return mapBeliefRow(row, now);
}
