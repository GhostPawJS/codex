import { type Readable, Writable } from 'node:stream';
import { runCliCommand } from './cli_commands.ts';
import { cliVersion } from './cli_version.ts';
import { isErrorResult, type JsonSchema, type SurfaceTool } from './surface_types.ts';
import { validateInput } from './validate_input.ts';

export interface ToolCliOptions<TCtx> {
	bin: string;
	version: string;
	description: string;
	defaultDbPath?: () => string | undefined;
	describeDb?: (options: { db?: string }) => string;
	formatResult?: (
		result: unknown,
		tool: SurfaceTool<TCtx>,
		input: Record<string, unknown>,
		quiet: boolean,
		compact?: boolean,
	) => string;
	tools: readonly SurfaceTool<TCtx>[];
	openContext(
		opts: { db?: string },
		readOnly?: boolean,
		stderr?: Writable,
		report?: (before: number, after: number) => void,
	): TCtx | Promise<TCtx>;
	closeContext?: (ctx: TCtx) => void | Promise<void>;
	commands?: {
		batch?: {
			path: string;
			aliases: string[];
			run(
				ctx: TCtx,
				ids: number[],
				quiet: boolean,
				compact: boolean,
			): { text: string; data: unknown; code: number; diagnostic: string };
		};
		alias?: (ctx: TCtx, args: string[]) => { text: string; data: unknown; code?: number };
		mcp?: (opts: { db?: string }) => unknown | Promise<unknown>;
		skill?: (args: string[]) => string | Promise<string>;
	};
	stdin?: Readable & { isTTY?: boolean };
	stdout?: Writable;
	stderr?: Writable;
}
export async function runToolCli<TCtx>(
	argv: string[],
	options: ToolCliOptions<TCtx>,
): Promise<number> {
	const originalOptions = options;
	const notice = (opts: { db?: string }) => {
		if (opts.db !== undefined || process.env.GHOSTPAW_QUIET === '1') return;
		const end = argv.indexOf('--');
		if (argv.slice(0, end < 0 ? argv.length : end).some((arg) => arg === '--quiet' || arg === '-q'))
			return;
		const path = originalOptions.defaultDbPath?.();
		if (path !== undefined)
			(originalOptions.stderr ?? process.stderr).write(`using default db ${path}\n`);
	};
	options = {
		...options,
		openContext: (opts, readOnly, stderr, report) => {
			notice(opts);
			return originalOptions.openContext(opts, readOnly, stderr, report);
		},
		...(options.commands?.mcp
			? {
					commands: {
						...options.commands,
						mcp: (opts: { db?: string }) => {
							notice(opts);
							return originalOptions.commands?.mcp?.(opts);
						},
					},
				}
			: {}),
	};
	if (process.env.GHOSTPAW_OUTPUT === 'json') argv = ['--json', ...argv];
	argv = argv.map((arg, i) =>
		argv.slice(0, i).includes('--') ? arg : ({ '-q': '--quiet', '-j': '--json' }[arg] ?? arg),
	);
	const end = argv.indexOf('--');
	if (
		argv
			.slice(0, end < 0 ? argv.length : end)
			.some((arg) => ['--version', '-V', '-v'].includes(arg))
	) {
		if (!argv.includes('--quiet'))
			(options.stdout ?? process.stdout).write(
				`${cliVersion(options.version, { bin: options.bin, args: argv })}\n`,
			);
		return 0;
	}
	const modern = await runCliCommand(argv, options);
	if (modern !== undefined) return modern;
	const quiet = argv.includes('--quiet');
	const explicitJson = argv.includes('--json');
	if (quiet)
		options = {
			...options,
			stdout: new Writable({
				write(_chunk, _encoding, cb) {
					cb();
				},
			}),
		};
	const stdout = options.stdout ?? process.stdout;
	const stderr = options.stderr ?? process.stderr;
	const stdin = options.stdin ?? process.stdin;
	const args = argv.filter(
		(arg) => arg !== '--quiet' && arg !== '--no-color' && !(explicitJson && arg === '--json'),
	);
	let db: string | undefined;
	let compact = false;
	const fail = (message: string, code = 2) => {
		stderr.write(`${message}\n`);
		if (explicitJson)
			stdout.write(`${JSON.stringify({ ok: false, error: { code: 'cli_error', message } })}\n`);
		return code;
	};
	for (let i = 0; i < args.length; i++) {
		if (args[i] === '--db') {
			if (!args[i + 1] || /^--[a-z]/i.test(args[i + 1] ?? '')) return fail('--db requires a path');
			db = args[i + 1];
			args.splice(i, 2);
			i--;
		} else if (args[i] === '--compact') {
			compact = true;
			args.splice(i, 1);
			i--;
		}
	}
	const ctxOptions = db === undefined ? {} : { db };
	const command = args.shift() ?? 'help';
	const normalize = (name: string) => name.replace(/[-_]/g, '').toLowerCase();
	if (['help', '--help', '-h'].includes(command)) {
		stdout.write(
			`${options.bin} ${options.version}\n${options.description}\n\nUsage: ${options.bin} [--db path] <command>\nCommands: tools [--json], describe <tool>, call <tool> [JSON|-], <tool> --parameter value, mcp, skill\nOptions: --help, --version, --compact\n\n${options.tools.map((tool) => `${tool.name}  ${tool.description}`).join('\n')}\n`,
		);
		return 0;
	}
	if (['--version', '-V', '-v', 'version'].includes(command)) {
		stdout.write(`${cliVersion(options.version, { bin: options.bin, args: argv })}\n`);
		return 0;
	}
	if (command === 'tools') {
		stdout.write(
			explicitJson
				? `${JSON.stringify(
						options.tools.map(({ handler: _handler, cli: _cli, ...tool }) => tool),
						null,
						2,
					)}\n`
				: `${options.tools.map((tool) => `${tool.name}\t${tool.description.replace(/\s+/g, ' ')}`).join('\n')}\n`,
		);
		return 0;
	}
	if (command === 'skill') {
		if (!options.commands?.skill) return fail('skill command unavailable');
		try {
			const text = await options.commands.skill(args);
			stdout.write(explicitJson ? `${JSON.stringify(text)}\n` : text);
			return 0;
		} catch (error) {
			return fail(error instanceof Error ? error.message : String(error));
		}
	}
	if (command === 'mcp') {
		if (!options.commands?.mcp) return fail('mcp command unavailable');
		await options.commands.mcp(ctxOptions);
		return 0;
	}
	const name = command === 'call' || command === 'describe' ? args.shift() : command;
	const tool = options.tools.find((tool) => normalize(tool.name) === normalize(name ?? ''));
	if (!tool) return fail(`Unknown tool: ${name ?? ''}`);
	if (command === 'describe' && explicitJson) {
		const { handler: _handler, cli: _cli, ...description } = tool;
		stdout.write(`${JSON.stringify(description, null, 2)}\n`);
		return 0;
	}
	if (command === 'describe') {
		stdout.write(
			`${tool.name}\n${tool.description}\nUse when: ${tool.whenToUse ?? ''}\nNot for: ${tool.whenNotToUse ?? ''}\nRead only: ${tool.readOnly ?? false}\n\nParameter | Type | Required | Description\n${Object.entries(
				tool.inputSchema.properties ?? {},
			)
				.map(
					([key, schema]) =>
						`${key} | ${schema.type ?? 'oneOf'} | ${tool.inputSchema.required?.includes(key) ?? false} | ${schema.description ?? ''}`,
				)
				.join('\n')}\n\n${JSON.stringify(tool.inputSchema, null, 2)}\n`,
		);
		return 0;
	}
	let input: unknown = {};
	try {
		const readStdin = async () => {
			let text = '';
			for await (const chunk of stdin) text += String(chunk);
			return text;
		};
		if (command === 'call') {
			if (args.length > 1) return fail('Expected a single JSON argument');
			const raw = args[0];
			input = JSON.parse(
				raw === '-' || (raw === undefined && !stdin.isTTY) ? await readStdin() : (raw ?? '{}'),
			);
		} else {
			const values: Record<string, unknown> = {};
			const coerce = (value: string, schema: JsonSchema): unknown => {
				if (schema.type === 'number' || schema.type === 'integer') return Number(value);
				if (schema.type === 'boolean') {
					if (!['true', 'false'].includes(value)) throw new Error('Expected true or false');
					return value === 'true';
				}
				if (schema.type === 'object' || schema.type === 'array') return JSON.parse(value);
				if (schema.oneOf) {
					for (const branch of schema.oneOf) {
						try {
							const converted = coerce(value, branch);
							if (!validateInput(branch, converted).length) return converted;
						} catch {
							/* Try the next schema. */
						}
					}
				}
				return value;
			};
			while (args.length) {
				const flag = args.shift();
				if (!flag?.startsWith('--')) return fail(`Expected parameter flag: ${flag}`);
				const equal = flag.indexOf('=');
				const key = equal === -1 ? flag.slice(2) : flag.slice(2, equal);
				const property = Object.keys(tool.inputSchema.properties ?? {}).find(
					(name) => normalize(name) === normalize(key),
				);
				if (!property) return fail(`Unknown parameter: ${key}`);
				const schema = tool.inputSchema.properties?.[property] as JsonSchema;
				const raw =
					equal === -1
						? schema.type === 'boolean' && (!args[0] || args[0].startsWith('--'))
							? 'true'
							: args.shift()
						: flag.slice(equal + 1);
				if (raw === undefined) return fail(`Missing value: ${key}`);
				if (schema.type === 'array' && !raw.startsWith('[')) {
					const prior = values[property];
					values[property] = [
						...(Array.isArray(prior) ? prior : []),
						coerce(raw, schema.items ?? {}),
					];
				} else values[property] = coerce(raw, schema);
			}
			input = values;
		}
	} catch (cause) {
		return fail(`Invalid input: ${cause instanceof Error ? cause.message : String(cause)}`, 2);
	}
	const errors = validateInput(tool.inputSchema, input);
	if (errors.length) return fail(errors.join('\n'), 2);
	let context: TCtx;
	try {
		context = await options.openContext(ctxOptions, tool.readOnly, stderr);
	} catch (cause) {
		if (cause instanceof Error && 'exitCode' in cause)
			return fail(cause.message, Number(cause.exitCode));
		return fail(String(cause), (cause as { code?: string }).code === 'not_found' ? 3 : 70);
	}
	try {
		if (tool.name === 'retire_belief') stderr.write(`${tool.description}\n`);
		const result = await tool.handler(context, input as Record<string, unknown>);
		stdout.write(`${JSON.stringify(result, null, compact ? undefined : 2)}\n`);
		if (
			typeof result === 'object' &&
			result !== null &&
			'outcome' in result &&
			result.outcome === 'needs_clarification'
		)
			return 2;
		const errorCode = (result as { error?: { code?: string } }).error?.code;
		if (errorCode === 'invalid_input') return 2;
		if (errorCode === 'not_found') return 3;
		if (errorCode === 'conflict' || errorCode === 'version_mismatch') return 4;
		return isErrorResult(result) ? 1 : 0;
	} catch (cause) {
		return fail(String(cause), 70);
	} finally {
		await options.closeContext?.(context);
	}
}
