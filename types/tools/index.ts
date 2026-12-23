/** The `tools` namespace: structured, validated tools for language models. */
import type {
	BELIEF_CATEGORIES,
	BELIEF_SOURCES,
	BeliefDetailRecord,
	BeliefRecord,
	DismissalRecord,
	FlagResultItem,
	LogRecord,
	RecallResultItem,
	RememberBeliefInput,
	RememberResult,
	StatusRecord,
	TrendRecord,
} from '../beliefs.ts';
import type { CodexDb } from '../database.ts';
import type { ImportBeliefsResult } from '../write.ts';

type ToolEntityKind = 'belief' | 'dismissal';

type ToolOutcomeKind = 'success' | 'no_op' | 'needs_clarification' | 'error';

type ToolErrorCode =
	| 'clarification_needed'
	| 'invalid_input'
	| 'invalid_state'
	| 'not_found'
	| 'system_error';

type ToolErrorKind = 'domain' | 'protocol' | 'system';

type ToolWarningCode = 'empty_result' | 'partial_match' | 'unchanged' | 'no_match' | 'duplicate';

type ToolClarificationCode = 'ambiguous_action' | 'ambiguous_target' | 'missing_required_choice';

type ToolNextStepHintKind = 'ask_user' | 'inspect_item' | 'review_view' | 'retry_with' | 'use_tool';

interface ToolEntityRef {
	kind: ToolEntityKind;
	id: number;
	title?: string | undefined;
}

interface ToolWarning {
	code: ToolWarningCode;
	message: string;
}

interface ToolNextStepHint {
	kind: ToolNextStepHintKind;
	message: string;
	tool?: string | undefined;
	suggestedInput?: Record<string, unknown> | undefined;
}

interface ToolBaseResult {
	ok: boolean;
	outcome: ToolOutcomeKind;
	summary: string;
	entities: ToolEntityRef[];
	warnings?: ToolWarning[] | undefined;
	next?: ToolNextStepHint[] | undefined;
}

interface ToolSuccess<TData> extends ToolBaseResult {
	ok: true;
	outcome: 'success' | 'no_op';
	data: TData;
}

interface ToolNeedsClarification extends ToolBaseResult {
	ok: false;
	outcome: 'needs_clarification';
	clarification: {
		code: ToolClarificationCode;
		question: string;
		missing: string[];
	};
}

interface ToolFailure extends ToolBaseResult {
	ok: false;
	outcome: 'error';
	error: {
		kind: ToolErrorKind;
		code: ToolErrorCode;
		message: string;
		recovery?: string | undefined;
		details?: Record<string, unknown> | undefined;
	};
}

type ToolResult<TData> = ToolFailure | ToolNeedsClarification | ToolSuccess<TData>;

interface ToolResultOptions {
	entities?: ToolEntityRef[] | undefined;
	next?: ToolNextStepHint[] | undefined;
	warnings?: ToolWarning[] | undefined;
}

declare function toolWarning(code: ToolWarningCode, message: string): ToolWarning;

declare function toolSuccess<TData>(
	summary: string,
	data: TData,
	options?: ToolResultOptions,
): ToolSuccess<TData>;

declare function toolNoOp<TData>(
	summary: string,
	data: TData,
	options?: ToolResultOptions,
): ToolSuccess<TData>;

declare function toolNeedsClarification(
	code: ToolClarificationCode,
	question: string,
	missing: string[],
	options?: ToolResultOptions,
): ToolNeedsClarification;

declare function toolFailure(
	kind: ToolErrorKind,
	code: ToolErrorCode,
	summary: string,
	message: string,
	options?: ToolResultOptions,
): ToolFailure;

type JsonSchemaType = 'array' | 'boolean' | 'integer' | 'number' | 'object' | 'string';

interface JsonSchema {
	type?: JsonSchemaType | undefined;
	description?: string | undefined;
	properties?: Record<string, JsonSchema> | undefined;
	required?: string[] | undefined;
	items?: JsonSchema | undefined;
	enum?: readonly (string | number | boolean)[] | undefined;
	oneOf?: readonly JsonSchema[] | undefined;
}

type ToolSideEffects = 'none' | 'writes_state';

type ToolInputDescriptions = Record<string, string>;

type ToolOutputDescription = string;

type ToolEntityKindSet = readonly ('belief' | 'dismissal')[];

interface CodexToolDefinition<TInput = Record<string, unknown>, TOutput = unknown> {
	name: string;
	description: string;
	whenToUse: string;
	whenNotToUse: string;
	sideEffects: ToolSideEffects;
	readOnly: boolean;
	supportsClarification: boolean;
	targetKinds: ToolEntityKindSet;
	inputDescriptions: ToolInputDescriptions;
	outputDescription: ToolOutputDescription;
	inputSchema: JsonSchema;
	handler: {
		bivarianceHack(db: CodexDb, input: TInput): ToolResult<TOutput>;
	}['bivarianceHack'];
}

// biome-ignore lint/suspicious/noExplicitAny: a registry holds tools of every input and output.
type ToolDefinitionRegistry = readonly CodexToolDefinition<any, any>[];

declare function defineCodexTool<TInput, TOutput>(
	tool: CodexToolDefinition<TInput, TOutput>,
): CodexToolDefinition<TInput, TOutput>;

declare function stringSchema(description: string): JsonSchema;

declare function numberSchema(description: string): JsonSchema;

declare function integerSchema(description: string): JsonSchema;

declare function booleanSchema(description: string): JsonSchema;

declare function arraySchema(items: JsonSchema, description: string): JsonSchema;

declare function objectSchema(
	properties: Record<string, JsonSchema>,
	required?: string[],
	description?: string,
): JsonSchema;

declare function enumSchema(values: readonly string[], description: string): JsonSchema;

declare function oneOfSchema(schemas: readonly JsonSchema[], description: string): JsonSchema;

declare function literalSchema(value: string, description: string): JsonSchema;

declare function nullableStringSchema(description: string): JsonSchema;

interface DismissProximityToolData {
	dismissal: DismissalRecord;
}

type DismissProximityToolResult = ToolResult<DismissProximityToolData>;

declare function dismissProximityToolHandler(
	db: CodexDb,
	input: {
		beliefA: number;
		beliefB: number;
	},
): DismissProximityToolResult;

declare const dismissProximityTool: CodexToolDefinition<
	{
		beliefA: number;
		beliefB: number;
	},
	DismissProximityToolData
>;

interface ImportBeliefsToolInput {
	items?: RememberBeliefInput[];
	input?: string;
	dryRun?: boolean;
}

declare function importBeliefsToolHandler(
	db: CodexDb,
	input: ImportBeliefsToolInput,
): ToolResult<ImportBeliefsResult>;

declare const importBeliefsTool: CodexToolDefinition<ImportBeliefsToolInput, ImportBeliefsResult>;

interface InspectCodexItemToolData {
	detail: BeliefDetailRecord;
	lineage: BeliefRecord[];
}

type InspectCodexItemToolResult = ToolResult<InspectCodexItemToolData>;

declare function inspectCodexItemToolHandler(
	db: CodexDb,
	input: {
		beliefId: number;
	},
): InspectCodexItemToolResult;

declare const inspectCodexItemTool: CodexToolDefinition<
	{
		beliefId: number;
	},
	InspectCodexItemToolData
>;

interface RememberBeliefToolData {
	belief: RememberResult;
	nearest?: {
		id: number;
		claim: string;
		similarity: number;
	};
}

type RememberBeliefToolResult = ToolResult<RememberBeliefToolData>;

declare function rememberBeliefToolHandler(
	db: CodexDb,
	input: {
		claim: string;
		source: (typeof BELIEF_SOURCES)[number];
		category: (typeof BELIEF_CATEGORIES)[number];
		certainty?: number;
		provenance?: string;
		topic?: string;
		allowDuplicate?: boolean;
	},
): RememberBeliefToolResult;

declare const rememberBeliefTool: CodexToolDefinition<
	{
		claim: string;
		source: (typeof BELIEF_SOURCES)[number];
		category: (typeof BELIEF_CATEGORIES)[number];
		certainty?: number;
		provenance?: string;
		topic?: string;
		allowDuplicate?: boolean;
	},
	RememberBeliefToolData
>;

interface RetireBeliefToolData {
	deletedIds: number[];
}

type RetireBeliefToolResult = ToolResult<RetireBeliefToolData>;

declare function retireBeliefToolHandler(
	db: CodexDb,
	input: {
		beliefId: number;
	},
): RetireBeliefToolResult;

declare const retireBeliefTool: CodexToolDefinition<
	{
		beliefId: number;
	},
	RetireBeliefToolData
>;

type ReviewCodexView = 'list' | 'flags' | 'log' | 'status' | 'trends' | 'duplicates';

type ReviewCodexPayload =
	| {
			view: 'list';
			data: BeliefRecord[];
	  }
	| {
			view: 'flags';
			data: FlagResultItem[];
	  }
	| {
			view: 'log';
			data: LogRecord[];
	  }
	| {
			view: 'status';
			data: StatusRecord & {
				prefixCounts?: {
					prefix: string;
					count: number;
				}[];
			};
	  }
	| {
			view: 'duplicates';
			data: {
				beliefA: number;
				beliefB: number;
				claimA: string;
				claimB: string;
				similarity: number;
			}[];
	  }
	| {
			view: 'trends';
			data: TrendRecord;
	  };

interface ReviewCodexToolData {
	payload: ReviewCodexPayload;
}

type ReviewCodexToolResult = ToolResult<ReviewCodexToolData>;

declare function reviewCodexToolHandler(
	db: CodexDb,
	input: {
		view: ReviewCodexView;
		topic?: string;
		limit?: number;
		now?: number;
		byPrefix?: boolean;
		crossEntity?: boolean;
	},
): ReviewCodexToolResult;

declare const reviewCodexTool: CodexToolDefinition<
	{
		view: ReviewCodexView;
		topic?: string;
		limit?: number;
		now?: number;
		byPrefix?: boolean;
		crossEntity?: boolean;
	},
	ReviewCodexToolData
>;

interface ReviseBeliefToolInput {
	action: 'confirm' | 'correct' | 'merge' | 'forget' | 'defer';
	beliefId?: number;
	beliefIds?: number[];
	claim?: string;
	successorId?: number;
	deferredUntil?: number;
	source?: (typeof BELIEF_SOURCES)[number];
	category?: (typeof BELIEF_CATEGORIES)[number];
	certainty?: number;
	provenance?: string;
	topic?: string;
}

type ReviseBeliefToolResult = ToolResult<Record<string, unknown>>;

declare function reviseBeliefToolHandler(
	db: CodexDb,
	input: ReviseBeliefToolInput,
): ReviseBeliefToolResult;

declare const reviseBeliefTool: CodexToolDefinition<ReviseBeliefToolInput, Record<string, unknown>>;

interface SearchCodexToolData {
	results: RecallResultItem[];
}

type SearchCodexToolResult = ToolResult<SearchCodexToolData>;

declare function searchCodexToolHandler(
	db: CodexDb,
	input: {
		query: string;
		fts?: boolean;
		prefix?: string;
		topic?: string;
		limit?: number;
		minScore?: number;
		category?: string;
		source?: string;
	},
): SearchCodexToolResult;

declare const searchCodexTool: CodexToolDefinition<
	{
		query: string;
		fts?: boolean;
		prefix?: string;
		topic?: string;
		limit?: number;
		minScore?: number;
		category?: string;
		source?: string;
	},
	SearchCodexToolData
>;

interface TranslateErrorOptions {
	summary?: string | undefined;
	next?: ToolNextStepHint[] | undefined;
}

declare function translateToolError(error: unknown, options?: TranslateErrorOptions): ToolFailure;

declare function withToolHandling<TArgs extends unknown[], TResult>(
	fn: (...args: TArgs) => TResult,
	options?: TranslateErrorOptions,
): (...args: TArgs) => TResult | ToolFailure;

declare function beliefNotFoundHints(beliefId: number): ToolNextStepHint[];

interface CodexToolMapping {
	source: string;
	tool: string;
	action?: string | undefined;
	view?: string | undefined;
}

declare const codexToolMappings: readonly CodexToolMapping[];

declare const searchCodexToolName = 'search_codex';

declare const reviewCodexToolName = 'review_codex';

declare const inspectCodexItemToolName = 'inspect_codex_item';

declare const rememberBeliefToolName = 'remember_belief';

declare const reviseBeliefToolName = 'revise_belief';

declare const retireBeliefToolName = 'retire_belief';

declare const dismissProximityToolName = 'dismiss_proximity';

declare const importBeliefsToolName = 'import_beliefs';

declare function inspectItemNext(beliefId: number, claim?: string): ToolNextStepHint;

declare function useToolNext(
	tool: string,
	message: string,
	suggestedInput?: Record<string, unknown>,
): ToolNextStepHint;

declare function reviewViewNext(
	view: 'flags' | 'status' | 'log' | 'trends',
	message: string,
): ToolNextStepHint;

declare function retryNext(
	message: string,
	suggestedInput?: Record<string, unknown>,
): ToolNextStepHint;

declare function searchNext(query: string, message: string): ToolNextStepHint;

declare function dismissNext(beliefA: number, beliefB: number): ToolNextStepHint;

declare function reviseNext(action: string, beliefId: number, message: string): ToolNextStepHint;

declare function toBeliefRef(record: BeliefRecord): ToolEntityRef;

declare function toBeliefIdRef(id: number, claim?: string): ToolEntityRef;

declare function toDismissalRef(record: DismissalRecord): ToolEntityRef;

declare const codexTools: (
	| CodexToolDefinition<
			{
				beliefA: number;
				beliefB: number;
			},
			DismissProximityToolData
	  >
	| CodexToolDefinition<ImportBeliefsToolInput, ImportBeliefsResult>
	| CodexToolDefinition<
			{
				beliefId: number;
			},
			InspectCodexItemToolData
	  >
	| CodexToolDefinition<
			{
				claim: string;
				source: (typeof BELIEF_SOURCES)[number];
				category: (typeof BELIEF_CATEGORIES)[number];
				certainty?: number;
				provenance?: string;
				topic?: string;
				allowDuplicate?: boolean;
			},
			RememberBeliefToolData
	  >
	| CodexToolDefinition<
			{
				beliefId: number;
			},
			RetireBeliefToolData
	  >
	| CodexToolDefinition<
			{
				view: 'flags' | 'status' | 'log' | 'trends' | 'list' | 'duplicates';
				topic?: string;
				limit?: number;
				now?: number;
				byPrefix?: boolean;
				crossEntity?: boolean;
			},
			ReviewCodexToolData
	  >
	| CodexToolDefinition<ReviseBeliefToolInput, Record<string, unknown>>
	| CodexToolDefinition<
			{
				query: string;
				fts?: boolean;
				prefix?: string;
				topic?: string;
				limit?: number;
				minScore?: number;
				category?: string;
				source?: string;
			},
			SearchCodexToolData
	  >
)[];

declare function listCodexToolDefinitions(): (
	| CodexToolDefinition<
			{
				beliefA: number;
				beliefB: number;
			},
			DismissProximityToolData
	  >
	| CodexToolDefinition<ImportBeliefsToolInput, ImportBeliefsResult>
	| CodexToolDefinition<
			{
				beliefId: number;
			},
			InspectCodexItemToolData
	  >
	| CodexToolDefinition<
			{
				claim: string;
				source: (typeof BELIEF_SOURCES)[number];
				category: (typeof BELIEF_CATEGORIES)[number];
				certainty?: number;
				provenance?: string;
				topic?: string;
				allowDuplicate?: boolean;
			},
			RememberBeliefToolData
	  >
	| CodexToolDefinition<
			{
				beliefId: number;
			},
			RetireBeliefToolData
	  >
	| CodexToolDefinition<
			{
				view: 'flags' | 'status' | 'log' | 'trends' | 'list' | 'duplicates';
				topic?: string;
				limit?: number;
				now?: number;
				byPrefix?: boolean;
				crossEntity?: boolean;
			},
			ReviewCodexToolData
	  >
	| CodexToolDefinition<ReviseBeliefToolInput, Record<string, unknown>>
	| CodexToolDefinition<
			{
				query: string;
				fts?: boolean;
				prefix?: string;
				topic?: string;
				limit?: number;
				minScore?: number;
				category?: string;
				source?: string;
			},
			SearchCodexToolData
	  >
)[];

declare function getCodexToolByName(name: string):
	| CodexToolDefinition<
			{
				beliefA: number;
				beliefB: number;
			},
			DismissProximityToolData
	  >
	| CodexToolDefinition<ImportBeliefsToolInput, ImportBeliefsResult>
	| CodexToolDefinition<
			{
				beliefId: number;
			},
			InspectCodexItemToolData
	  >
	| CodexToolDefinition<
			{
				claim: string;
				source: (typeof BELIEF_SOURCES)[number];
				category: (typeof BELIEF_CATEGORIES)[number];
				certainty?: number;
				provenance?: string;
				topic?: string;
				allowDuplicate?: boolean;
			},
			RememberBeliefToolData
	  >
	| CodexToolDefinition<
			{
				beliefId: number;
			},
			RetireBeliefToolData
	  >
	| CodexToolDefinition<
			{
				view: 'flags' | 'status' | 'log' | 'trends' | 'list' | 'duplicates';
				topic?: string;
				limit?: number;
				now?: number;
				byPrefix?: boolean;
				crossEntity?: boolean;
			},
			ReviewCodexToolData
	  >
	| CodexToolDefinition<ReviseBeliefToolInput, Record<string, unknown>>
	| CodexToolDefinition<
			{
				query: string;
				fts?: boolean;
				prefix?: string;
				topic?: string;
				limit?: number;
				minScore?: number;
				category?: string;
				source?: string;
			},
			SearchCodexToolData
	  >
	| null;

declare function summarizeCount(count: number, singular: string, plural?: string): string;

export {
	arraySchema,
	beliefNotFoundHints,
	booleanSchema,
	codexToolMappings,
	codexTools,
	defineCodexTool,
	dismissNext,
	dismissProximityTool,
	dismissProximityToolHandler,
	dismissProximityToolName,
	enumSchema,
	getCodexToolByName,
	importBeliefsTool,
	importBeliefsToolHandler,
	importBeliefsToolName,
	inspectCodexItemTool,
	inspectCodexItemToolHandler,
	inspectCodexItemToolName,
	inspectItemNext,
	integerSchema,
	listCodexToolDefinitions,
	literalSchema,
	nullableStringSchema,
	numberSchema,
	objectSchema,
	oneOfSchema,
	rememberBeliefTool,
	rememberBeliefToolHandler,
	rememberBeliefToolName,
	retireBeliefTool,
	retireBeliefToolHandler,
	retireBeliefToolName,
	retryNext,
	reviewCodexTool,
	reviewCodexToolHandler,
	reviewCodexToolName,
	reviewViewNext,
	reviseBeliefTool,
	reviseBeliefToolHandler,
	reviseBeliefToolName,
	reviseNext,
	searchCodexTool,
	searchCodexToolHandler,
	searchCodexToolName,
	searchNext,
	stringSchema,
	summarizeCount,
	toBeliefIdRef,
	toBeliefRef,
	toDismissalRef,
	toolFailure,
	toolNeedsClarification,
	toolNoOp,
	toolSuccess,
	toolWarning,
	translateToolError,
	useToolNext,
	withToolHandling,
};
export type {
	CodexToolDefinition,
	CodexToolMapping,
	DismissProximityToolData,
	DismissProximityToolResult,
	ImportBeliefsToolInput,
	InspectCodexItemToolData,
	InspectCodexItemToolResult,
	JsonSchema,
	JsonSchemaType,
	RememberBeliefToolData,
	RememberBeliefToolResult,
	RetireBeliefToolData,
	RetireBeliefToolResult,
	ReviewCodexToolData,
	ReviewCodexToolResult,
	ReviseBeliefToolResult,
	SearchCodexToolData,
	SearchCodexToolResult,
	ToolBaseResult,
	ToolClarificationCode,
	ToolDefinitionRegistry,
	ToolEntityKind,
	ToolEntityKindSet,
	ToolEntityRef,
	ToolErrorCode,
	ToolErrorKind,
	ToolFailure,
	ToolInputDescriptions,
	ToolNextStepHint,
	ToolNextStepHintKind,
	ToolOutcomeKind,
	ToolOutputDescription,
	ToolResult,
	ToolSideEffects,
	ToolSuccess,
	ToolWarning,
	ToolWarningCode,
};
