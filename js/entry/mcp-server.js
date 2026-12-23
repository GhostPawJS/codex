import { serveCodexMcp } from './mcp.js';

const args = process.argv.slice(2);
let dbPath;
for (let index = 0; index < args.length; index += 2) {
	if (args[index] !== '--db' || !args[index + 1])
		throw new Error('Usage: node dist/mcp-server.js [--db <path>]');
	dbPath = args[index + 1];
}
await serveCodexMcp(dbPath === undefined ? {} : { dbPath });
