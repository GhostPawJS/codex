import type { CodexDb } from '../database.ts';
import { serveMcpStdio } from '../surfaces/mcp_stdio.ts';
import { codexOwnedMcpServer } from './codex_owned_mcp_server.ts';
export async function serveCodexMcp(
	options: { db?: CodexDb; dbPath?: string } = {},
): Promise<void> {
	const { server, close } = codexOwnedMcpServer(options);
	try {
		await serveMcpStdio(server);
	} finally {
		close();
	}
}
