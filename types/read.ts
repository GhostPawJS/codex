/** The `read` namespace: queries that never change the database. */
import type {
	BeliefDetailRecord,
	BeliefRecord,
	FlagResultItem,
	LogRecord,
	ProximityResultItem,
	RecallOptions,
	RecallResultItem,
	StatusRecord,
	TrendRecord,
} from './beliefs.ts';
import type { CodexDb } from './database.ts';

declare function getBeliefDetail(
	db: CodexDb,
	beliefId: number,
	now?: number,
): BeliefDetailRecord | null;

declare function getBeliefLineage(db: CodexDb, beliefId: number, now?: number): BeliefRecord[];

declare function getStatus(db: CodexDb, now?: number): StatusRecord;

declare function getTrends(db: CodexDb): TrendRecord;

declare function listBeliefProximity(
	db: CodexDb,
	beliefId: number,
	limit?: number,
	threshold?: number,
	now?: number,
): ProximityResultItem[];

/** List active beliefs by id with an optional exact topic filter. */
declare function listBeliefs(
	db: CodexDb,
	options?: {
		topic?: string;
		limit?: number;
		now?: number;
	},
): BeliefRecord[];

declare function listFlags(db: CodexDb, now?: number): FlagResultItem[];

declare function listLog(db: CodexDb, limit?: number): LogRecord[];

declare function listQueryAliases(db: CodexDb): {
	term: string;
	alias: string;
	createdAt: number;
}[];

declare function recall(db: CodexDb, query: string, options?: RecallOptions): RecallResultItem[];

export {
	getBeliefDetail,
	getBeliefLineage,
	getStatus,
	getTrends,
	listBeliefProximity,
	listBeliefs,
	listFlags,
	listLog,
	listQueryAliases,
	recall,
};
