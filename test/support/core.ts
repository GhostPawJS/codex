/**
 * Unit access to the transpiled OCaml core, below the published surface.
 * Each export only converts between JavaScript values and OCaml's lists, options and variants.
 */
import type { BeliefRecord, BeliefRow, CodexDb } from '@ghostpaw/codex';
import type { JsonSchema } from '@ghostpaw/codex/mcp';

const load = (name: string) =>
	import(new URL(`../../_build/default/js/dist/js/${name}.js`, import.meta.url).href);
const [
	aliases,
	args,
	belief,
	cli,
	codec,
	db,
	dismissal,
	embedding,
	importing,
	jsonSchema,
	kinds,
	mcp,
	nearby,
	neighbours,
	opening,
	given,
	recall,
	review,
	schema,
	skill,
	store,
	text,
	validate,
	vec,
	version,
] = await Promise.all(
	[
		'aliases',
		'args',
		'belief',
		'cli',
		'codec',
		'db',
		'dismissal',
		'embedding',
		'import',
		'json_schema',
		'kinds',
		'mcp_api',
		'nearby',
		'neighbours',
		'opening',
		'given',
		'recall',
		'review',
		'schema',
		'skill',
		'store',
		'text',
		'validate',
		'vec',
		'version',
	].map(load),
);

type List<T> = 0 | { hd: T; tl: List<T> };
const toList = <T>(items: readonly T[]): List<T> =>
	items.reduceRight<List<T>>((tl, hd) => ({ hd, tl }), 0);
const toArray = <T>(list: List<T>): T[] => {
	const items: T[] = [];
	for (let rest = list; rest; rest = rest.tl) items.push(rest.hd);
	return items;
};
export class CliRefusal extends Error {
	readonly exitCode: number | undefined;
	constructor(message: string | undefined, exitCode: number | undefined) {
		super(message);
		this.exitCode = exitCode;
	}
}
/** Turns the core's refusal, an OCaml exception, into an ordinary error. */
const surfacing = <T>(run: () => T): T => {
	try {
		return run();
	} catch (error) {
		const refusal = error as { MEL_EXN_ID?: string; message?: string; exit?: number };
		if (refusal.MEL_EXN_ID === opening.Refused) throw new CliRefusal(refusal.message, refusal.exit);
		throw error;
	}
};

export const codexVersion: string = version.current;
export const resolveNow = (now?: number): number => given.time(now);

// Vectors
export const normalizeVector = (values: number[]): Float32Array => vec.unit_of(values);
export const cosineSimilarity = (a: Float32Array, b: Float32Array): number => vec.similarity(a, b);
export const serializeVectorBlob = (vector: Float32Array): Uint8Array => vec.to_blob(vector);
export const deserializeVectorBlob = (value: unknown): Float32Array | null =>
	vec.of_blob(value) ?? null;
export const buildQueryEmbedding = (
	query: string,
	weights?: ReadonlyMap<string, number>,
): Float32Array =>
	embedding.of_tokens(weights && ((token: string) => weights.get(token) ?? 1), text.tokens(query));

// Beliefs
export const normalizeClaim = (claim: string): string => text.normalize(claim);
export const prepareBeliefStorage = (claim: string) => {
	const { normalized, vector } = store.prepare(claim);
	return {
		claimNormalized: normalized as string,
		embedding: serializeVectorBlob(vector),
		embeddingNorm: Math.sqrt(vec.norm2(vector)),
		embeddingDim: vector.length as number,
		embeddingVersion: embedding.version as string,
	};
};
export const mapBeliefRow = (row: BeliefRow, now: number): BeliefRecord =>
	codec.belief(belief.of_row(now, row));
export const getStrengthTier = (certainty: number): string =>
	kinds.strength_name(belief.tier(certainty));
export const computeFreshness = (verifiedAt: number, now: number, evidence: number): number =>
	belief.freshness(now, verifiedAt, evidence);
export const getActiveBeliefRow = (connection: CodexDb, id: number): { id: number } | null => {
	const found = store.find(connection, id, 0);
	return found && belief.is_active(found) ? found : null;
};
export const assertActiveBeliefExists = (connection: CodexDb, id: number): void => {
	store.active(connection, id, 0);
};
export const collectLineageIds = (connection: CodexDb, id: number): number[] =>
	toArray(store.lineage_ids(connection, id));
export const parseBeliefImport = (input: string): unknown[] => toArray(importing.parse(input));

// Vocabulary and validation
export const BELIEF_SOURCES: string[] = toArray(kinds.source_names);
export const BELIEF_CATEGORIES: string[] = toArray(kinds.category_names);
export const FLAG_REASON_CODES: string[] = [0, 1, 2, 3, 4, 5].map((flag) => kinds.flag_name(flag));
export const sourceInitialCertainty = (source: string): number =>
	kinds.initial_certainty(kinds.source_of_name(source));
export const assertBeliefClaim = (claim: string): void => validate.claim(claim);
export const assertBeliefSource = (source: string): void => validate.source(source);
export const assertBeliefCategory = (category: string): void => validate.category(category);
export const clampCertainty = (certainty: number): number => validate.certainty(certainty);
export const validateInput = (declared: JsonSchema, value: unknown): string[] =>
	toArray(jsonSchema.validate(undefined, jsonSchema.of_json(declared), value));

// Recall
export const normalizeQueryAlias = (term: string, alias: string): [string, string] =>
	aliases.words(term, alias);
export const expandQuery = (connection: CodexDb, query: string): string => {
	const tokens = text.tokens(query);
	const added = toArray<string>(aliases.expand(connection, tokens)).slice(toArray(tokens).length);
	return [query, ...added].join(' ');
};
export const queryTokenWeights = (connection: CodexDb, query: string) => {
	const { table, common_only } = recall.weigh(
		connection,
		aliases.expand(connection, text.tokens(query)),
	);
	return {
		weights: table as Map<string, number>,
		commonOnly: common_only as boolean,
	};
};
export const computeEvidenceFloor = (evidence: number): number => recall.evidence_floor(evidence);
export const computeRecallWeight = (
	certainty: number,
	freshness: number,
	evidence: number,
): number => recall.recall_weight({ certainty, freshness, evidence });
export const reciprocalRank = (rank: number): number => recall.reciprocal(rank);
export const hybridRecall = (
	query: Float32Array,
	candidates: { id: number; vector: Float32Array; lexicalRank: number }[],
	minScore: number,
): { id: number }[] =>
	toArray<{ belief: { id: number } }>(
		recall.fuse(
			query,
			new Map(candidates.map(({ id, lexicalRank }) => [id, lexicalRank])),
			toList(
				candidates.map(({ id, vector }) => [
					{ id, certainty: 1, freshness: 1, evidence: 1 },
					vector,
				]),
			),
			minScore,
		),
	).map((hit) => hit.belief);

// Review
export const FLAG_GRACE_MS: number = review.grace_ms;
const flagOf = (name: string) => FLAG_REASON_CODES.indexOf(name);
export const flagWeight = (flag: string): number => kinds.flag_weight(flagOf(flag));
export const computeReviewPriority = (freshness: number, flags: string[]): number =>
	review.priority(freshness, toList(flags.map(flagOf)));

// Storage
export const installSchema = (connection: CodexDb): void => schema.ensure(connection);
export const withTransaction = <T>(connection: CodexDb, run: () => T): T =>
	db.transaction(connection, run);
interface Postings {
	slots: Int32Array;
	weights: Float32Array;
	count: number;
}
interface Vectors {
	ids: number[];
	vectors: Float32Array[];
	norms: number[];
}
const views = new WeakMap<object, Vectors>();
/** The embeddings kept in memory for searches, put together again from where each is filed. */
export const currentVectors = (connection: CodexDb): Vectors => {
	// Like the engine, keep nothing of an open transaction: file it under an object used only here.
	const owner = db.is_idle(connection)
		? connection
		: { prepare: connection.prepare.bind(connection), exec: connection.exec.bind(connection) };
	const [memory, revision] = nearby.recollect(owner);
	const snapshot = memory?.TAG === 1 ? memory._0 : nearby.load(owner, revision);
	const view = views.get(snapshot) ?? { ids: [], vectors: [], norms: [] };
	views.set(snapshot, view);
	const { ids, norms, dimensions } = snapshot.neighbours;
	const vectors: Float32Array[] = ids.map(() => new Float32Array(dimensions.length));
	dimensions.forEach(({ slots, weights, count }: Postings, dimension: number) => {
		for (let at = 0; at < count; at++)
			(vectors[slots[at] as number] as Float32Array)[dimension] = weights[at] as number;
	});
	const isKept = (_: unknown, slot: number) => norms[slot] !== neighbours.gone;
	return Object.assign(view, {
		ids: ids.filter(isKept),
		vectors: vectors.filter(isKept),
		norms: norms.filter(isKept),
	});
};
export const canonicalizeBeliefPair = (a: number, b: number): [number, number] =>
	dismissal.ordered(a, b);
export const recordDismissal = (connection: CodexDb, a: number, b: number, now: number) => {
	const { belief_a, count, resurface_after } = dismissal.record(connection, a, b, now);
	return { belief_a, dismiss_count: count, resurface_after };
};
export const isPairDismissed = (connection: CodexDb, a: number, b: number, now: number): boolean =>
	toArray(dismissal.hidden_from(connection, a, now)).includes(b);

// Opening databases
export const openForWriting = (path: string): CodexDb => opening.open_write(undefined, path)[0];
export const readSnapshot = <T>(path: string, run: (connection: CodexDb) => T): T =>
	surfacing(() => opening.read(path, run));

// Command line
export interface CliArgument {
	name: string;
	type: 'string' | 'number' | 'integer' | 'boolean' | 'json';
	short?: string;
	enum?: number[];
	repeated?: boolean;
	file?: boolean;
}
export const parseCliArgs = (
	argv: string[],
	spec: { flags?: CliArgument[]; positionals?: CliArgument[] },
): Record<string, unknown> => {
	const declare = (argument: CliArgument) => ({
		name: argument.name,
		key: argument.name.replace(/-([a-z])/g, (_, letter: string) => letter.toUpperCase()),
		short: argument.short,
		kind: ['string', 'number', 'integer', 'boolean', 'json'].indexOf(argument.type),
		shown: argument.type,
		repeated: argument.repeated ?? false,
		description: '',
		enum: toList((argument.enum ?? []).map(String)),
		file: argument.file ?? false,
		parse: undefined,
	});
	const declared = {
		command: 'test',
		about: '',
		flags: toList((spec.flags ?? []).map(declare)),
		positionals: toList((spec.positionals ?? []).map(declare)),
	};
	return surfacing(() =>
		Object.fromEntries(toArray<[string, unknown]>(args.parse(toList(argv), declared))),
	);
};
export const parseReviewDate = (raw: string): number =>
	surfacing(() => cli.date_parser('now', true, raw));
export const parseDeferralDate = (raw: string): number =>
	surfacing(() => cli.date_parser('deferred-until', false, raw));
export const renderWorkflowGuide = (guide: { content: string }): string => skill.guide(guide);
export const renderSkillMarkdown = (): string => skill.markdown();
export const renderCodexSkillCommand = (argv: string[]): string => {
	const { TAG, _0 } = skill.command(toList(argv));
	if (TAG === 0) return _0;
	throw new Error(_0);
};

// MCP
export const ownedMcpServer = (options: { dbPath: string }) => {
	const [server, close] = mcp.own(options);
	return {
		server: server as import('@ghostpaw/codex/mcp').McpServer,
		close: close as () => void,
	};
};
