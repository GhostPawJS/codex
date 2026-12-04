import type { CodexDb } from '../database.ts';
import { createMcpServer } from '../surfaces/mcp_server.ts';
import { codexMcpOptions } from './codex_mcp_options.ts';
import { openCodexDb } from './open_codex_db.ts';
import { resolveCodexDbPath } from './resolve_codex_db_path.ts';

export function codexOwnedMcpServer(options: { db?: CodexDb; dbPath?: string }) {
	const path = resolveCodexDbPath(options.dbPath === undefined ? {} : { flag: options.dbPath });
	let memory: CodexDb | undefined;
	const config = codexMcpOptions(() => options.db as CodexDb);
	const tools = config.tools.map((tool) => ({
		...tool,
		handler: async (_ctx: CodexDb, input: Record<string, unknown>) => {
			const owned = await openCodexDb(path, { readOnly: tool.readOnly });
			try {
				return await tool.handler(owned, input);
			} finally {
				owned.close();
			}
		},
	}));
	const server = options.db
		? createMcpServer(config)
		: path === ':memory:'
			? createMcpServer(
					codexMcpOptions(async () => {
						memory = await openCodexDb(path);
						return memory;
					}),
				)
			: createMcpServer({ ...config, tools });
	return { server, close: () => memory?.close() };
}
