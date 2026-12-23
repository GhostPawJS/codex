import { run } from '#melange/main.js';
import { serveCodexMcp } from './mcp.js';

run((dbPath) => serveCodexMcp({ dbPath }));
