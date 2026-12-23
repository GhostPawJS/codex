/** Records, inputs and options of the belief store. */

declare const BELIEF_SOURCES: readonly ['explicit', 'observed', 'distilled', 'inferred'];

declare const BELIEF_CATEGORIES: readonly [
	'preference',
	'fact',
	'procedure',
	'capability',
	'custom',
];

declare const FLAG_REASON_CODES: readonly [
	'stale',
	'fading',
	'single_evidence',
	'unstable',
	'low_trust',
	'gap',
];

declare const STRENGTH_TIERS: readonly ['strong', 'fading', 'faint'];

type BeliefSource = (typeof BELIEF_SOURCES)[number];

type BeliefCategory = (typeof BELIEF_CATEGORIES)[number];

type FlagReasonCode = (typeof FLAG_REASON_CODES)[number];

type StrengthTier = (typeof STRENGTH_TIERS)[number];

interface BeliefRow {
	/** Optional exact topic label. */
	topic?: string | null;
	id: number;
	claim: string;
	claim_normalized: string;
	certainty: number;
	evidence: number;
	source: BeliefSource;
	category: BeliefCategory;
	created_at: number;
	verified_at: number;
	superseded_by: number | null;
	provenance: string | null;
	provenance_sources?: string;
	deferred_until: number | null;
	embedding: unknown;
	embedding_norm: number | null;
	embedding_dim: number | null;
	embedding_version: string | null;
}

interface BeliefRecord {
	/** Optional exact topic label. */
	topic?: string | undefined;
	id: number;
	claim: string;
	claimNormalized: string;
	certainty: number;
	evidence: number;
	source: BeliefSource;
	category: BeliefCategory;
	createdAt: number;
	verifiedAt: number;
	supersededBy: number | null;
	/** @deprecated Use provenanceSources for the complete origin history. */
	provenance: string | null;
	/** Append-only origin references; provenance is the legacy single-value view. */
	provenanceSources?: string[];
	deferredUntil: number | null;
	freshness: number;
	strength: StrengthTier;
	/** Certainty-only tier used by status integrity, independent of freshness. */
	integrityTier?: StrengthTier;
	isActive: boolean;
	lastChangedAt: number;
}

interface RecallScoreParts {
	lexicalRank: number | null;
	semanticRank: number | null;
	lexicalRrf: number;
	semanticRrf: number;
	semanticSimilarity: number;
	recallWeight: number;
	finalScore: number;
}

interface RecallResultItem extends BeliefRecord {
	recallScore: number;
	scoreParts: RecallScoreParts;
}

interface FlagResultItem extends BeliefRecord {
	reasonCodes: FlagReasonCode[];
	reviewPriority: number;
	lineageDepth: number;
}

interface CertaintyDistribution {
	veryLow: number;
	low: number;
	moderate: number;
	high: number;
	veryHigh: number;
}

interface EvidenceDistribution {
	single: number;
	few: number;
	moderate: number;
	strong: number;
}

interface StatusRecord {
	newUnconfirmed: number;
	denominator: number;
	activeBeliefCount: number;
	totalBeliefCount: number;
	integrity: number;
	strengthCounts: Record<StrengthTier, number>;
	sourceCounts: Record<BeliefSource, number>;
	categoryCounts: Record<BeliefCategory, number>;
	certaintyDistribution: CertaintyDistribution;
	evidenceDistribution: EvidenceDistribution;
	averageCertainty: number;
	averageFreshness: number;
}

type LogRecordType = 'deferred' | 'remembered' | 'confirmed' | 'revised' | 'forgotten' | 'merged';

interface LogRecord {
	id: number;
	type: LogRecordType;
	at: number;
	claim: string;
}

interface TrendRecord {
	growingCategories: Array<{
		category: BeliefCategory;
		count: number;
	}>;
	calibrationAlerts: string[];
	revisedHighCertaintyCount: number;
	repeatedlyRevisedCount: number;
}

interface ProximityResultItem extends BeliefRecord {
	similarity: number;
}

interface BeliefDetailRecord extends BeliefRecord {
	activeSuccessorId?: number | null;
	lineageDepth: number;
	proximity: ProximityResultItem[];
	versionDiff: {
		before: string;
		after: string;
	} | null;
}

interface WriteOptions {
	provenance?: string | undefined;
	now?: number | undefined;
}

interface RememberOptions extends WriteOptions {
	skipProximity?: boolean | undefined;
}

interface CorrectOptions extends WriteOptions {
	skipProximity?: boolean | undefined;
}

interface ForgetOptions extends WriteOptions {
	successorId?: number | undefined;
}

interface RememberResult extends BeliefRecord {
	duplicate?: boolean;
	proximity: ProximityResultItem[];
}

interface CorrectResult extends BeliefRecord {
	supersededId: number;
	proximity: ProximityResultItem[];
}

interface RememberBeliefInput {
	/** Optional exact topic label. */
	topic?: string | undefined;
	allowDuplicate?: boolean;
	claim: string;
	source: BeliefSource;
	category: BeliefCategory;
	certainty?: number | undefined;
	provenance?: string | null | undefined;
}

interface CorrectBeliefInput {
	/** Optional exact topic label. */
	topic?: string | undefined;
	claim: string;
	source?: BeliefSource | undefined;
	category?: BeliefCategory | undefined;
	certainty?: number | undefined;
	provenance?: string | null | undefined;
}

interface MergeBeliefsInput {
	/** Optional exact topic label. */
	topic?: string | undefined;
	beliefIds: number[];
	claim?: string | undefined;
	source?: BeliefSource | undefined;
	category?: BeliefCategory | undefined;
	certainty?: number | undefined;
	provenance?: string | null | undefined;
	successorId?: number | undefined;
}

interface RecallOptions {
	/** Optional exact topic label. */
	topic?: string | undefined;
	fts?: boolean | undefined;
	prefix?: string | undefined;
	limit?: number | undefined;
	minScore?: number | undefined;
	category?: BeliefCategory | undefined;
	source?: BeliefSource | undefined;
	now?: number | undefined;
}

interface DismissalRow {
	belief_a: number;
	belief_b: number;
	dismiss_count: number;
	resurface_after: number;
}

interface DismissalRecord {
	beliefA: number;
	beliefB: number;
	dismissCount: number;
	resurfaceAfter: number;
}

export { BELIEF_CATEGORIES, BELIEF_SOURCES, FLAG_REASON_CODES, STRENGTH_TIERS };
export type {
	BeliefCategory,
	BeliefDetailRecord,
	BeliefRecord,
	BeliefRow,
	BeliefSource,
	CertaintyDistribution,
	CorrectBeliefInput,
	CorrectOptions,
	CorrectResult,
	DismissalRecord,
	DismissalRow,
	EvidenceDistribution,
	FlagReasonCode,
	FlagResultItem,
	ForgetOptions,
	LogRecord,
	LogRecordType,
	MergeBeliefsInput,
	ProximityResultItem,
	RecallOptions,
	RecallResultItem,
	RecallScoreParts,
	RememberBeliefInput,
	RememberOptions,
	RememberResult,
	StatusRecord,
	StrengthTier,
	TrendRecord,
	WriteOptions,
};
