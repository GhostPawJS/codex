// Bundles the transpiled OCaml core into the published npm files.
//   node scripts/npm/build.mjs [output directory] [--bundle-only]
import { spawnSync } from 'node:child_process';
import { chmodSync, mkdirSync, rmSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { parseArgs } from 'node:util';
import { build } from 'esbuild';
import { build as declare } from 'tsup';

const root = resolve(import.meta.dirname, '../..');
const melange = join(root, '_build/default/js/dist/js');
const { values, positionals } = parseArgs({
	options: { 'bundle-only': { type: 'boolean', default: false } },
	allowPositionals: true,
});
const output = resolve(positionals[0] ?? join(root, 'dist'));

if (!values['bundle-only']) {
	const { error, status } = spawnSync('opam', ['exec', '--', 'dune', 'build', '@npm'], {
		cwd: root,
		stdio: 'inherit',
	});
	if (error)
		throw new Error('Building needs opam with OCaml 5.4, dune and melange; see AGENTS.md.', {
			cause: error,
		});
	if (status !== 0) process.exit(1);
}

/** Finds transpiled modules, all of which are free of import side effects. */
const transpiled = {
	name: 'melange',
	setup({ onResolve }) {
		onResolve({ filter: /^(#melange|\.{1,2}|melange[\w.]*)\// }, ({ path, resolveDir }) => {
			if (path.startsWith('#melange/'))
				return { path: join(melange, path.slice(9)), sideEffects: false };
			if (!resolveDir.startsWith(join(melange, '..'))) return undefined;
			const base = path.startsWith('.') ? resolveDir : join(melange, '../node_modules');
			return { path: join(base, path), sideEffects: false };
		});
	},
};

const bundle = (options) =>
	build({
		absWorkingDir: root,
		bundle: true,
		platform: 'node',
		target: 'node24',
		plugins: [transpiled],
		minify: true,
		legalComments: 'none',
		logLevel: 'warning',
		...options,
		metafile: true,
	});

rmSync(output, { recursive: true, force: true });
mkdirSync(output, { recursive: true });

const library = ['index', 'mcp'].map((name) => ({ in: `js/entry/${name}.js`, out: name }));
const programs = ['cli', 'mcp-server'].map((name) => ({ in: `js/entry/${name}.js`, out: name }));
const results = await Promise.all([
	bundle({ entryPoints: library, outdir: output, format: 'esm' }),
	bundle({ entryPoints: library, outdir: output, format: 'cjs', outExtension: { '.js': '.cjs' } }),
	bundle({
		entryPoints: programs,
		outdir: output,
		format: 'esm',
		banner: { js: '#!/usr/bin/env node' },
	}),
	declare({
		config: false,
		entry: { index: 'types/index.ts', mcp: 'types/mcp.ts' },
		format: ['esm', 'cjs'],
		dts: { only: true },
		outDir: output,
		silent: true,
	}),
]);
for (const { out } of programs) chmodSync(join(output, `${out}.js`), 0o755);

if (process.env.EXPLAIN)
	for (const { metafile } of results.slice(0, 3))
		for (const [name, { bytes, inputs }] of Object.entries(metafile.outputs)) {
			console.log(`\n${name} ${bytes}`);
			const sizes = Object.entries(inputs).map(([path, input]) => [input.bytesInOutput, path]);
			for (const [size, path] of sizes.sort((a, b) => b[0] - a[0]).slice(0, 30))
				console.log(String(size).padStart(7), path.replace(/^.*dist\//, ''));
		}
