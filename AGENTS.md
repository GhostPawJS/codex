# @ghostpaw/codex

Local belief and memory engine for Node.js on SQLite, with a structured tool
facade, an MCP server, a CLI and an Agent Skill generated from the same tools.

## Use

Install with `npm install @ghostpaw/codex` in a consuming project.

```ts
import { DatabaseSync } from 'node:sqlite';
import { initCodexTables, read, write } from '@ghostpaw/codex';
const db = new DatabaseSync('codex.db');
db.exec('PRAGMA journal_mode = WAL; PRAGMA busy_timeout = 5000');
initCodexTables(db);
const { id } = write.remember(db, { claim: 'Deploys go out on Tuesdays.', source: 'explicit', category: 'procedure' });
read.recall(db, 'when do we deploy');
```

The library caller owns the database connection. The MCP server and CLI open
`--db <path>`, `GHOSTPAW_CODEX_DB` or `~/.ghostpaw/codex.db` with busy_timeout=5000. Reads open read-only. Writes and `migrate` use WAL. MCP: `npx -y @ghostpaw/codex mcp`.

Tools live in `core/tools.ml` and are exported through `tools`
(`tools.codexTools`, synchronous `handler(db, input)`). Results have
`{ ok, outcome, summary, entities, next?, data | error }`.

## Layout

The engine is written once in OCaml and built twice: natively for the binary
and with Melange for the npm package.

- `core/`: all behavior and no platform code: storage and domain model (`schema`, `store`, `belief`, `remember`, `revise`, `recall`, `proximity`, `review`), tools (`tool`, `tools`, `guides`), surfaces (`cli`, `manual`, `mcp`, `skill`).
- `native/`, `js/`: the platform modules `core/` relies on (`Db`, `Text`, `Num`, `Json`, `Zone`, `Vec`, `Host`, …), same names and interfaces on both sides. `native/` binds the SQLite in `vendor/sqlite/`; `js/` binds `node:sqlite` and adds the JavaScript API in `js/entry/`.
- `lib/`: the public OCaml library `ghostpaw-codex` (module `Codex`), documented in `codex.mli`. The engine below it is `ghostpaw-codex.engine` and may change at any time.
- `bin/`: the native command line.
- `types/`: TypeScript declarations of the npm package.
- `native/unicode_data.ml` is generated from Node's Unicode tables by `scripts/unicode/generate.mjs`.
- `scripts/npm/`: npm bundle; `scripts/release/`: Linux and macOS binaries; `scripts/sea/`: Windows binary, smoke test, startup benchmark.
- `scripts/surfaces/`: generator for `SKILL.md`, `skills/codex/`, `plugin.json`, `mcp.json`, `.claude-plugin/`, `server.json`, `mcpb/manifest.json`. Never edit those outputs by hand; run `npm run surfaces`.
- `scripts/guard/`: size, API, consumer and startup guards; `scripts/bench/`: benchmarks.
- `docs/`: detailed usage documentation.

## Contribute

Use Node 24 and opam with OCaml 5.4 (`opam install dune melange.6.0.1-54`,
and hunt at the commit named in `.github/actions/ocaml/action.yml`).
`npm run check` is the single gate: build, types, lint, tests on both builds,
zero runtime dependencies (`npm run check:deps`), generated-surface drift,
gzip size budgets (`budgets.json`), the public API snapshot
(`api-surface.json`), a packed-tarball consumer install and cold-start budgets.
Use node:test and node:assert, with *.test.ts in `test/`. `npm run test:native`
runs the command-line tests against the native binary. `npm run test:hunt` runs
the OCaml suites in `test/hunt/` and `test/library/`: properties that compare the engine with plain
reference versions, a model of all writes, cost limits, several domains, and the
native binary under crashes and crowds. A failing property prints its seed;
`HUNT_SEED` repeats it and `HUNT_COUNT` runs more cases. `test/surface/recorded_cli.json` and
`test/recorded_library.json` hold complete answers of release 0.8.0; the files
next to them replay those and say how to record. `test/parity/` compares
two builds, for example this one and a published release, on the same input.
Both builds must print and store the same bytes.
Assert real behavior; preserve existing assertions and coverage.

The package has zero runtime dependencies. Do not add runtime dependencies.
Keep exported APIs, tool names and fields, CLI flags, MCP behavior and
database schemas compatible. Make additive changes only.
Update budgets and the API snapshot (`npm run budgets:update`) only on purpose,
and say why in the commit message.
Record changes under Unreleased in CHANGELOG.md in neutral maintainer prose.

Release with `npm run release:patch` or `npm run release:minor`; the tag
triggers npm trusted publishing with provenance, the GitHub release with
`server.mcpb`, and the MCP Registry update.
Maintainers run releases after review; leave task changes uncommitted.

CLI values are literal, including leading `@`. Use JSON stdin (`-`) for long
input. Belief additions reuse active normalized duplicates unless
`--allow-duplicate` is set; CLI merges require `--claim`.
