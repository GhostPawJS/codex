/** The `write` namespace: every mutation, each in its own transaction. */
import type {
	BeliefRecord,
	CorrectBeliefInput,
	CorrectOptions,
	CorrectResult,
	DismissalRecord,
	ForgetOptions,
	MergeBeliefsInput,
	RememberBeliefInput,
	RememberOptions,
	RememberResult,
	WriteOptions,
} from './beliefs.ts';
import type { CodexDb } from './database.ts';

declare function addQueryAlias(
	db: CodexDb,
	term: string,
	alias: string,
	options?: {
		now?: number;
	},
): void;

declare function confirmBelief(db: CodexDb, beliefId: number, options?: WriteOptions): BeliefRecord;

declare function correctBelief(
	db: CodexDb,
	beliefId: number,
	input: CorrectBeliefInput,
	options?: CorrectOptions,
): CorrectResult;

declare function deferBelief(
	db: CodexDb,
	beliefId: number,
	deferredUntil: number,
	options?: WriteOptions,
): BeliefRecord;

declare function deleteBelief(db: CodexDb, beliefId: number): number[];

declare function forgetBelief(db: CodexDb, beliefId: number, options?: ForgetOptions): BeliefRecord;

interface ImportBeliefsResult {
	committed: boolean;
	dryRun: boolean;
	items: {
		index: number;
		id?: number;
		duplicate?: boolean;
		error?: string;
	}[];
}

declare function importBeliefs(
	db: CodexDb,
	inputs: readonly RememberBeliefInput[],
	options?: {
		dryRun?: boolean;
	},
): ImportBeliefsResult;

declare function mergeBeliefs(
	db: CodexDb,
	input: MergeBeliefsInput,
	options?: WriteOptions,
): BeliefRecord;

declare function remember(
	db: CodexDb,
	input: RememberBeliefInput,
	options?: RememberOptions,
): RememberResult;

declare function removeQueryAlias(db: CodexDb, term: string, alias: string): boolean;

declare function dismissProximityPair(
	db: CodexDb,
	beliefA: number,
	beliefB: number,
	options?: WriteOptions,
): DismissalRecord;

export {
	addQueryAlias,
	confirmBelief,
	correctBelief,
	deferBelief,
	deleteBelief,
	dismissProximityPair,
	forgetBelief,
	importBeliefs,
	mergeBeliefs,
	remember,
	removeQueryAlias,
};
export type { ImportBeliefsResult };
