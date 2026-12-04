import type { CodexDb } from '../database.ts';
import { CodexValidationError } from '../errors.ts';
import { resolveNow } from '../resolve_now.ts';
import { withTransaction } from '../with_transaction.ts';
import { assertActiveBeliefExists } from './assert_active_belief_exists.ts';
import { reloadBelief } from './get_belief_row.ts';
import { inheritProvenance } from './inherit_provenance.ts';
import { insertBelief } from './insert_belief_sql.ts';
import { prepareBeliefStorage } from './prepare_belief_storage.ts';
import { sourceInitialCertainty } from './source_initial_certainty.ts';
import type { BeliefRecord, BeliefRow, MergeBeliefsInput, WriteOptions } from './types.ts';
import { assertBeliefTopic, clampCertainty } from './validators.ts';

export function mergeBeliefs(
	db: CodexDb,
	input: MergeBeliefsInput,
	options?: WriteOptions,
): BeliefRecord {
	assertBeliefTopic(input.topic);
	const uniqueIds = [...new Set(input.beliefIds)];
	if (
		uniqueIds.length === 0 ||
		(uniqueIds.length < 2 &&
			(input.successorId === undefined || uniqueIds.includes(input.successorId)))
	) {
		throw new CodexValidationError(
			'Merging beliefs requires at least two distinct active beliefs.',
		);
	}
	const timestamp = resolveNow(options?.now);
	return withTransaction(db, () => {
		const beliefs = uniqueIds.map((beliefId) => assertActiveBeliefExists(db, beliefId));
		const existing =
			input.successorId === undefined ? undefined : assertActiveBeliefExists(db, input.successorId);
		const primary = existing ?? (beliefs[0] as BeliefRow);
		const merged = beliefs.filter((belief) => belief.id !== existing?.id);
		const evidence = merged.reduce((sum, belief) => sum + belief.evidence, existing?.evidence ?? 0);
		const source = input.source ?? primary.source;
		const certainty = clampCertainty(
			input.certainty ??
				Math.max(
					sourceInitialCertainty(source),
					primary.certainty,
					...beliefs.map((belief) => belief.certainty),
				),
		);
		const provenance =
			input.provenance ??
			(beliefs.every((belief) => belief.provenance === primary.provenance)
				? primary.provenance
				: null);
		let successorId: number;
		if (existing) {
			successorId = existing.id;
			if (input.topic !== undefined)
				db.prepare('UPDATE beliefs SET topic=? WHERE id=?').run(input.topic, successorId);
			db.prepare('UPDATE beliefs SET evidence = ?, certainty = ?, provenance = ? WHERE id = ?').run(
				evidence,
				certainty,
				provenance,
				successorId,
			);
		} else {
			const claim = input.claim ?? beliefs.map((belief) => belief.claim).join(' / ');
			successorId = insertBelief(
				db,
				{
					claim,
					source,
					category: input.category ?? primary.category,
					provenance,
					topic: input.topic ?? primary.topic ?? undefined,
				},
				prepareBeliefStorage(claim),
				timestamp,
				certainty,
				evidence,
			);
		}
		for (const belief of merged) {
			db.prepare(
				"UPDATE beliefs SET superseded_by = ?, superseded_reason = 'merged', verified_at = ? WHERE id = ?",
			).run(successorId, timestamp, belief.id);
		}
		inheritProvenance(
			db,
			successorId,
			merged.map((belief) => belief.id),
		);
		return reloadBelief(db, successorId, timestamp, 'Merged');
	});
}
