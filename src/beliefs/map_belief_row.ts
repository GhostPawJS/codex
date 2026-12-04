import { computeFreshness } from '../lib/freshness.ts';

import type { BeliefRecord, BeliefRow, StrengthTier } from './types.ts';

export function getStrengthTier(certainty: number): StrengthTier {
	return certainty >= 0.7 ? 'strong' : certainty >= 0.4 ? 'fading' : 'faint';
}

export function mapBeliefRow(row: BeliefRow, now: number): BeliefRecord {
	const freshness = computeFreshness(row.verified_at, now, row.evidence);
	const integrityTier = getStrengthTier(row.certainty);
	return {
		id: row.id,
		...(row.topic == null ? {} : { topic: row.topic }),
		claim: row.claim,
		claimNormalized: row.claim_normalized,
		certainty: row.certainty,
		evidence: row.evidence,
		source: row.source,
		category: row.category,
		createdAt: row.created_at,
		verifiedAt: row.verified_at,
		supersededBy: row.superseded_by,
		provenance: row.provenance,
		provenanceSources: row.provenance_sources
			? JSON.parse(row.provenance_sources)
			: row.provenance === null
				? []
				: [row.provenance],
		deferredUntil: row.deferred_until,
		freshness,
		strength: row.certainty >= 0.4 && freshness >= 0.7 ? 'strong' : integrityTier,
		integrityTier,
		isActive: row.superseded_by === null,
		lastChangedAt: Math.max(row.created_at, row.verified_at),
	};
}
