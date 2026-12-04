import type { CodexDb } from './database.ts';
import { codexOwnedMcpServer } from './surface/codex_owned_mcp_server.ts';

export { codexMcpInstructions } from './surface/codex_mcp_instructions.ts';
export { serveCodexMcp } from './surface/serve_codex_mcp.ts';
export type { McpServerOptions } from './surfaces/mcp_server.ts';
export {
	createMcpServer,
	MCP_LATEST_PROTOCOL_VERSION,
	MCP_SUPPORTED_PROTOCOL_VERSIONS,
} from './surfaces/mcp_server.ts';
export { serveMcpStdio } from './surfaces/mcp_stdio.ts';
export type * from './surfaces/surface_types.ts';

export function createCodexMcpServer(options: { db?: CodexDb; dbPath?: string } = {}) {
	return codexOwnedMcpServer(options).server;
}
