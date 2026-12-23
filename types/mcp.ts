/** @ghostpaw/codex/mcp: Model Context Protocol servers for codex and for custom tools. */
import type { Readable, Writable } from 'node:stream';
import type { CodexDb } from './database.ts';

declare const codexMcpInstructions =
	'Codex is a local belief and memory engine that records claims, evidence, certainty, and revision history. Search before you remember to avoid duplicates and recover relevant context. Inspect before you revise; use revise for confirmation, correction, merging, forgetting, or deferral. Use retire only for permanent erasure. Certainty is not truth: confidence and derived flags guide attention, never prove a claim. Preserve honest lineage when understanding changes and ask for clarification when the intended action is ambiguous.';

declare function serveCodexMcp(options?: { db?: CodexDb; dbPath?: string }): Promise<void>;

interface JsonSchema {
	type?: string | readonly string[] | undefined;
	description?: string | undefined;
	properties?: Record<string, JsonSchema> | undefined;
	required?: readonly string[] | undefined;
	enum?: readonly unknown[] | undefined;
	items?: JsonSchema | undefined;
	oneOf?: readonly JsonSchema[] | undefined;
}
interface SurfaceTool<TCtx> {
	name: string;
	cli?: {
		noun?: string;
		verb: string;
		positionals?: string[];
		valueParsers?: Record<string, (raw: string) => unknown>;
		/** Input properties whose CLI value may be `@path`, `@-` or `@@text`; every other value is literal. */
		fileArgs?: readonly string[];
		/** Opt in to raw stdin on a positional dash instead of a JSON object envelope. */
		stdinField?: string;
		action?: {
			property: string;
			verbs?: Record<string, string>;
			positionals?: Record<string, string[]>;
			flags?: Record<string, string[]>;
		};
	};
	example?: Record<string, unknown> | undefined;
	title?: string;
	description: string;
	inputSchema: JsonSchema & {
		type: 'object';
	};
	whenToUse?: string;
	whenNotToUse?: string;
	readOnly?: boolean;
	sideEffects?: string;
	handler(ctx: TCtx, input: Record<string, unknown>): unknown | Promise<unknown>;
}
interface ToolAnnotations {
	readOnlyHint: boolean;
	destructiveHint: boolean;
	idempotentHint: boolean;
	openWorldHint: boolean;
}
interface JsonRpcRequest {
	jsonrpc: '2.0';
	id?: string | number | null;
	method: string;
	params?: Record<string, unknown>;
}
interface JsonRpcError {
	code: number;
	message: string;
	data?: unknown;
}
type JsonRpcResponse = {
	jsonrpc: '2.0';
	id: string | number | null;
} & (
	| {
			result: object;
	  }
	| {
			error: JsonRpcError;
	  }
);
interface McpServer {
	handleMessage(msg: unknown): Promise<object | undefined>;
	handleLine(line: string): Promise<string | undefined>;
}
declare function isErrorResult(result: unknown): boolean;

declare const MCP_LATEST_PROTOCOL_VERSION = '2026-07-28';
declare const MCP_SUPPORTED_PROTOCOL_VERSIONS: readonly [
	'2026-07-28',
	'2025-11-25',
	'2025-06-18',
	'2025-03-26',
	'2024-11-05',
];
interface McpServerOptions<TCtx> {
	name: string;
	version: string;
	title?: string;
	description?: string;
	instructions?: string;
	tools: readonly SurfaceTool<TCtx>[];
	context: () => TCtx | Promise<TCtx>;
	annotations?: (tool: SurfaceTool<TCtx>) => ToolAnnotations;
	isErrorResult?: (result: unknown) => boolean;
}
declare function createMcpServer<TCtx>(options: McpServerOptions<TCtx>): McpServer;

declare function serveMcpStdio(
	server: McpServer,
	options?: {
		input?: Readable;
		output?: Writable;
	},
): Promise<void>;

declare function createCodexMcpServer(options?: { db?: CodexDb; dbPath?: string }): McpServer;

export {
	type JsonRpcError,
	type JsonRpcRequest,
	type JsonRpcResponse,
	type JsonSchema,
	MCP_LATEST_PROTOCOL_VERSION,
	MCP_SUPPORTED_PROTOCOL_VERSIONS,
	type McpServer,
	type McpServerOptions,
	type SurfaceTool,
	type ToolAnnotations,
	codexMcpInstructions,
	createCodexMcpServer,
	createMcpServer,
	isErrorResult,
	serveCodexMcp,
	serveMcpStdio,
};
