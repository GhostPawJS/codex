/**
 * Drives the command line as a user does: a real process with real streams and exit codes.
 * `CODEX_CLI` selects the program, so one suite covers the npm build and the native binary.
 */
import { spawn } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { resolve as absolute, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const at = (path: string) => fileURLToPath(new URL(path, import.meta.url));
const program = process.env.CODEX_CLI ? absolute(process.env.CODEX_CLI) : at('../../dist/cli.js');
export const isNative = !program.endsWith('.js');

/** Reason to skip tests that pin the clock: nothing can be loaded into a static executable. */
export const clockIsFixed =
	process.env.CODEX_CLI_STATIC !== undefined && 'a static executable has only the real clock';

/** Nothing a test forgets to say may lead to the database of whoever runs it. */
export const home = mkdtempSync(join(tmpdir(), 'codex-home-'));
const sandbox = { HOME: home, USERPROFILE: home, GHOSTPAW_CODEX_DB: undefined };
process.on('exit', () => rmSync(home, { recursive: true, force: true }));

export interface CliOptions {
	input?: string | Uint8Array;
	/** What the program writes to instead of a pipe. */
	stdout?: number;
	cwd?: string;
	env?: Record<string, string | undefined>;
	/** Pins the wall clock; the native binary needs the library built by `dune build @clock`. */
	now?: number;
}
export interface CliResult {
	code: number | null;
	out: string;
	err: string;
}

function frozen(now: number): Record<string, string | undefined> {
	const library = at('../../_build/default/test/frozen_clock.so');
	const clock = isNative
		? { DYLD_INSERT_LIBRARIES: library, LD_PRELOAD: library }
		: { NODE_OPTIONS: `--import=${new URL('../parity/frozen_clock.mjs', import.meta.url).href}` };
	return { ...clock, CODEX_TEST_NOW: String(now) };
}

export function runCli(args: readonly string[], options: CliOptions = {}): Promise<CliResult> {
	const { input = '', stdout = 'pipe', cwd = process.cwd(), env = {}, now } = options;
	const [command, ...prefix] = isNative ? [program] : [process.execPath, program];
	return new Promise((resolve, reject) => {
		const child = spawn(command as string, [...prefix, ...args], {
			cwd,
			env: { ...process.env, ...sandbox, ...(now === undefined ? {} : frozen(now)), ...env },
			stdio: ['pipe', stdout, 'pipe'],
		});
		const result: CliResult = { code: null, out: '', err: '' };
		child.stdout?.setEncoding('utf8').on('data', (text) => {
			result.out += text;
		});
		child.stderr?.setEncoding('utf8').on('data', (text) => {
			result.err += text;
		});
		child.on('error', reject);
		child.on('close', (code) => resolve({ ...result, code }));
		// A command that needs no input may exit first.
		child.stdin?.on('error', () => {});
		child.stdin?.end(input);
	});
}
