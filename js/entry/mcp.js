import { own } from '#melange/mcp_api.js';
import { serveMcpStdio } from './stdio.js';

export {
	codexMcpInstructions,
	createCodexMcpServer,
	createMcpServer,
	latest as MCP_LATEST_PROTOCOL_VERSION,
	supported as MCP_SUPPORTED_PROTOCOL_VERSIONS,
} from '#melange/mcp_api.js';
export { serveMcpStdio };

/** Serves a codex over standard input and output until the input ends. */
export async function serveCodexMcp(options = {}) {
	const [server, close] = own(options);
	try {
		await serveMcpStdio(server);
	} finally {
		close();
	}
}
