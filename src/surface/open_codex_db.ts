import {
	accessSync,
	closeSync,
	constants,
	existsSync,
	mkdirSync,
	openSync,
	realpathSync,
	statSync,
} from 'node:fs';
import { dirname } from 'node:path';
import { pathToFileURL } from 'node:url';
import type { CodexDb } from '../database.ts';
import { initCodexTables } from '../init_codex_tables.ts';
import { CliUsageError } from '../surfaces/cli_args.ts';
import { withTransaction } from '../with_transaction.ts';

interface OpenOptions {
	readOnly?: boolean | undefined;
	stderr?: { write(message: string): unknown } | undefined;
	report?: ((before: number, after: number) => void) | undefined;
}

export async function openCodexDb(path: string, options: OpenOptions = {}): Promise<CodexDb> {
	if (options.readOnly || path === ':memory:') return openDatabase(path, options);
	// SQLite can replace an empty WAL before reporting a read-only error.
	const blocked = [path, `${path}-wal`, `${path}-shm`, dirname(path)].filter((file) => {
		try {
			accessSync(file, constants.W_OK);
			return false;
		} catch (error) {
			return (error as NodeJS.ErrnoException).code !== 'ENOENT';
		}
	});
	try {
		return await openDatabase(path, options);
	} catch (error) {
		// SQLite extended result codes retain the primary code in the low byte.
		const { errcode, code } = error as { errcode?: number; code?: string };
		const primary = (errcode ?? 0) & 255;
		if (
			primary === 8 /* SQLITE_READONLY */ ||
			(blocked.length &&
				(primary === 14 /* SQLITE_CANTOPEN */ || code === 'EACCES' || code === 'EROFS'))
		)
			throw Object.assign(
				new Error(
					`Cannot write database: ${blocked.join(', ') || path} (read-only). Make the listed paths writable with chmod u+w.`,
				),
				{ exitCode: 1, code: 'read_only' },
			);
		throw error;
	}
}

async function openDatabase(
	path: string,
	{ readOnly = false, stderr = process.stderr, report }: OpenOptions = {},
): Promise<CodexDb> {
	const original = process.emitWarning;
	process.emitWarning = ((warning, ...args: unknown[]) => {
		const type =
			typeof args[0] === 'string'
				? args[0]
				: typeof args[0] === 'object' && args[0] !== null && 'type' in args[0]
					? args[0].type
					: warning instanceof Error
						? warning.name
						: undefined;
		const message = warning instanceof Error ? warning.message : warning;
		if (type === 'ExperimentalWarning' && message.startsWith('SQLite is an experimental feature'))
			return;
		Reflect.apply(original, process, [warning, ...args]);
	}) as typeof process.emitWarning;
	let sqlite: typeof import('node:sqlite');
	try {
		sqlite = process.getBuiltinModule('node:sqlite') as typeof sqlite;
	} finally {
		process.emitWarning = original;
	}
	const fileRead = readOnly && path !== ':memory:';
	if (fileRead && !existsSync(path))
		throw Object.assign(
			new Error(`Database not found: ${path} (it is created by the first write)`),
			{ exitCode: 3 },
		);
	if (!readOnly && path !== ':memory:') {
		const dir = dirname(path);
		try {
			mkdirSync(dir, { recursive: true, mode: 0o700 });
		} catch (error) {
			const code = (error as NodeJS.ErrnoException).code;
			const reason =
				code === 'ENOTDIR' || code === 'EEXIST'
					? 'a path component is not a directory'
					: code === 'EACCES' || code === 'EPERM'
						? 'permission denied'
						: code === 'EROFS'
							? 'read-only file system'
							: code;
			throw new CliUsageError(`Cannot create database directory ${dir}: ${reason}`);
		}
		try {
			closeSync(openSync(path, 'wx', 0o600));
		} catch (error) {
			if ((error as NodeJS.ErrnoException).code !== 'EEXIST') throw error;
		}
	}
	const db = fileRead
		? await openReadOnly(sqlite, realpathSync(path))
		: new sqlite.DatabaseSync(path);
	try {
		db.exec('PRAGMA busy_timeout=5000');
		const context = db as unknown as CodexDb;
		if (fileRead) {
			try {
				db.prepare(
					'SELECT topic, provenance_sources, superseded_reason FROM beliefs, query_aliases, dismissals, beliefs_fts LIMIT 0',
				);
			} catch (error) {
				if (error instanceof Error && /no such (table|column)/i.test(error.message))
					throw Object.assign(
						new Error(
							`${error.message}; database schema needs an upgrade; run ghostpaw-codex migrate (codex migrate).`,
						),
						{ exitCode: 1 },
					);
				throw error;
			}
			return context;
		}
		db.exec('PRAGMA journal_mode=WAL');
		const version = () => Number(db.prepare('PRAGMA schema_version').get()?.schema_version);
		const [before, after] = withTransaction(context, () => {
			const before = version();
			initCodexTables(context);
			return [before, version()] as const;
		});
		if (before && before !== after)
			stderr.write(`Codex database schema upgraded (${before} -> ${after}).\n`);
		report?.(before, after);
		if (readOnly) db.exec('PRAGMA query_only=ON');
		return context;
	} catch (error) {
		db.close();
		throw error;
	}
}

async function openReadOnly(sqlite: typeof import('node:sqlite'), path: string) {
	const wal = `${path}-wal`;
	const journal = `${path}-journal`;
	if (existsSync(wal) || existsSync(journal)) {
		if (existsSync(wal) && !existsSync(`${path}-shm`))
			throw new Error(
				'Database WAL index is unavailable; open the database for writing to recover it.',
			);
		const reader = new sqlite.DatabaseSync(path, { readOnly: true });
		try {
			// Pin the current WAL snapshot before yielding to the caller.
			reader.exec('PRAGMA busy_timeout=5000; BEGIN; SELECT rootpage FROM sqlite_master LIMIT 1');
			return reader;
		} catch (error) {
			reader.close();
			throw error;
		}
	}
	// SQLite can create sidecars even on a read-only open of a checkpointed WAL
	// database. Copy through an immutable handle and verify the source stayed
	// stable before exposing the snapshot to queries.
	const before = statSync(path, { bigint: true });
	const source = new sqlite.DatabaseSync(`${pathToFileURL(path).href}?immutable=1`, {
		readOnly: true,
	});
	try {
		const uri = `file:codex-${crypto.randomUUID()}?mode=memory&cache=shared`;
		const snapshot = new sqlite.DatabaseSync(uri);
		try {
			await sqlite.backup(source, uri);
			const after = statSync(path, { bigint: true });
			if (
				after.ino !== before.ino ||
				after.ctimeNs !== before.ctimeNs ||
				existsSync(wal) ||
				existsSync(journal)
			)
				throw new Error('Database changed while opening a read snapshot; retry the read.');
			snapshot.exec('PRAGMA query_only=ON');
			return snapshot;
		} catch (error) {
			snapshot.close();
			throw error;
		}
	} finally {
		source.close();
	}
}
