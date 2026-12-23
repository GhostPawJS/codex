import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { clockIsFixed, runCli } from '../support/cli.ts';

test(
	'read commands accept JSON, environment opts in, and retire always warns',
	{ skip: clockIsFixed },
	async () => {
		const dir = mkdtempSync(join(tmpdir(), 'codex-output-'));
		const invoke = (args: string[], output?: string) =>
			runCli([...args, '--db', join(dir, 'test.db')], {
				now: 1_790_000_000_000,
				env: { GHOSTPAW_OUTPUT: output },
			});
		try {
			const added = JSON.parse(
				(
					await invoke([
						'belief',
						'add',
						'Deploy Tuesdays',
						'--source',
						'explicit',
						'--category',
						'fact',
						'--json',
					])
				).out,
			);
			const id = String(added.data.belief.id);
			const commands = [
				['search', 'deploy'],
				...['flags', 'status', 'log', 'trends', 'duplicates'].map((view) => ['review', view]),
				['belief', 'show', id],
				['alias', 'list'],
				['tools'],
				['describe', 'retire_belief'],
				['version'],
				['--version'],
				['skill', '--list'],
				['skill'],
				['help'],
				['belief', 'retire', '--help'],
				['completions', 'bash'],
				['completions', 'zsh'],
				['completions', 'fish'],
			];
			for (const command of commands) {
				const explicit = await invoke([...command, '--json']);
				assert.equal(explicit.code, 0, command.join(' '));
				assert.doesNotThrow(() => JSON.parse(explicit.out), command.join(' '));
				const env = await invoke(command, 'json');
				assert.equal(env.code, 0, command.join(' '));
				assert.deepEqual(JSON.parse(env.out), JSON.parse(explicit.out));
			}
			const baseline = await invoke(['search', 'deploy']);
			assert.match(baseline.out, /Deploy Tuesdays/);
			assert.throws(() => JSON.parse(baseline.out));
			assert.equal((await invoke(['search', 'deploy'], 'text')).out, baseline.out);
			for (const command of [
				['belief', 'retire', id],
				['belief', 'retire', id, '--json'],
				['belief', 'retire', id, '--quiet'],
				['call', 'retire_belief', JSON.stringify({ beliefId: Number(id) })],
			]) {
				const result = await invoke(command);
				assert.equal(result.code, 0);
				assert.match(
					result.err,
					/WARNING:.*whole lineage.*predecessors\/successors.*cannot be undone.*belief forget.*soft removal/,
				);
			}
			const help = await invoke(['belief', 'retire', '--help']);
			assert.match(help.out, /WARNING:.*cannot be undone.*belief forget/);
		} finally {
			rmSync(dir, { recursive: true, force: true });
		}
	},
);
