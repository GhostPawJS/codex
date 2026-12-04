import type { CodexDb } from '../database.ts';
import type { PreparedBeliefStorage } from './prepare_belief_storage.ts';
import type { RememberBeliefInput } from './types.ts';
/** Shared insert columns and placeholders for belief creation. */
export const insertBeliefSql = `INSERT INTO beliefs ( claim, claim_normalized, certainty, evidence, source, category, created_at, verified_at, superseded_by, provenance, deferred_until, embedding, embedding_norm, embedding_dim, embedding_version, topic ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`;

export function insertBelief(
	db: CodexDb,
	input: RememberBeliefInput,
	prepared: PreparedBeliefStorage,
	timestamp: number,
	certainty: number,
	evidence = 1,
): number {
	return Number(
		db
			.prepare(insertBeliefSql)
			.run(
				input.claim,
				prepared.claimNormalized,
				certainty,
				evidence,
				input.source,
				input.category,
				timestamp,
				timestamp,
				null,
				input.provenance ?? null,
				null,
				prepared.embedding,
				prepared.embeddingNorm,
				prepared.embeddingDim,
				prepared.embeddingVersion,
				input.topic ?? null,
			).lastInsertRowid,
	);
}
