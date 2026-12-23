import assert from 'node:assert/strict';
import { test } from 'node:test';
import { createMcpServer } from '@ghostpaw/codex/mcp';

/** What a client sees in `isError` when a tool returns `value`. */
async function reported(value: unknown): Promise<boolean> {
	const server = createMcpServer({
		name: 'test',
		version: '1',
		context: () => null,
		tools: [
			{
				name: 'give',
				description: 'Return a value',
				inputSchema: { type: 'object' },
				handler: () => value,
			},
		],
	});
	await server.handleMessage({ jsonrpc: '2.0', id: 1, method: 'initialize' });
	const response = await server.handleMessage({
		jsonrpc: '2.0',
		id: 2,
		method: 'tools/call',
		params: { name: 'give', arguments: {} },
	});
	return (response as { result: { isError: boolean } }).result.isError;
}

test('default error predicate includes clarification but accepts ordinary objects', async () => {
	for (const value of [
		{ ok: false, outcome: 'error' },
		{ ok: false, outcome: 'needs_clarification' },
	])
		assert.equal(await reported(value), true);
	for (const value of [null, [], 0, { ok: true }, { error: 'text' }])
		assert.equal(await reported(value), false);
});
