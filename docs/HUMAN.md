# Codex — Human Usage

This document is for human operators and developers using Codex directly in
code.

It assumes you are working with the low-level public library surface exposed at
the package root through `initCodexTables`, `read`, `write`, `types`, and
`errors`.

If you are wiring Codex into an agent or LLM harness, read [`LLM.md`](LLM.md)
instead. That document covers the additive `soul`, `tools`, and `skills`
runtime. This document is about humans using the underlying library directly.

Contracts and vocabulary live in [`CONCEPT.md`](../CONCEPT.md). Exact entity
details live in the entity manuals under [`entities/`](entities/).

## Which Surface To Use

Human-facing direct usage usually looks like:

```ts
import { errors, initCodexTables, read, types, write } from '@ghostpaw/codex';
```

Use this surface when a human is still deciding what to capture, how to model
it, and when to revise — in application code, scripts, CLIs, backends, or
custom interfaces.

## Package Imports

| Symbol | Role |
|--------|------|
| `initCodexTables` | One-shot DDL for the canonical schema |
| `read` | Query namespace (`recall`, `getBeliefDetail`, `listFlags`, …) |
| `write` | Mutation namespace (`remember`, `confirmBelief`, `correctBelief`, …) |
| `types` | Shared TypeScript types and enums |
| `errors` | Error classes and `isCodexError` guard |
| `CodexDb` | Type alias for the database interface |
| `resolveNow`, `withTransaction` | Plumbing hooks for time and transactions |

Root re-exports also surface concrete error classes without the `errors.`
prefix.

## Minimal Session

```ts
import { DatabaseSync } from 'node:sqlite';
import { initCodexTables, read, write } from '@ghostpaw/codex';

const db = new DatabaseSync(':memory:');
db.exec('PRAGMA journal_mode = WAL');
db.exec('PRAGMA foreign_keys = ON');
initCodexTables(db);

// Capture a belief
const belief = write.remember(db, {
  claim: 'TypeScript improves maintainability',
  source: 'explicit',
  category: 'fact',
});

// Recall by topic
const results = read.recall(db, 'TypeScript benefits');

// Confirm when seen again
write.confirmBelief(db, belief.id);

// Inspect in detail
const detail = read.getBeliefDetail(db, belief.id);

// Check what needs attention
const flags = read.listFlags(db);
```

## The Human Modeling Rule

Codex works best when a human keeps its epistemic boundaries clean:

1. Put one testable proposition per belief. Split compound claims.
2. Choose the honest source: `explicit` if stated, `observed` if seen,
   `distilled` if extracted, `inferred` if concluded.
3. Choose the narrowest category: `preference`, `fact`, `procedure`,
   `capability`, or `custom`.
4. Do not inflate certainty. Let the source-weighted default start the belief
   honestly.
5. Use provenance to record where the information came from.

If those boundaries blur — compound claims, inflated sources, wrong categories —
every downstream surface (recall, flags, status, trends) works against
distorted data.

## Core Human Boundaries

### Belief vs. Note

A belief is one assertable proposition with confidence metadata: "The API uses
GraphQL", not "Meeting notes from March 14." If you want to preserve meeting
content, that is a journal or transcript. Codex stores what you *believe*, not
what you *heard*.

### Active vs. Superseded vs. Deleted

- **Active**: currently held and retrievable through recall.
- **Superseded**: replaced by a successor. Still visible in lineage for audit
  and reflection, but exits active recall.
- **Deleted**: no trace remains. Reserved for privacy and hard erasure.

Use `correctBelief` to supersede. Use `forgetBelief` to exit active recall
while preserving the audit trail. Use `deleteBelief` only for hard erasure.

### Source vs. Category

Source answers: how do I know this? Category answers: what kind of claim is
this? "The user prefers dark mode" is source `explicit` (they told me) and
category `preference` (it is a taste). "The API probably supports pagination"
is source `inferred` (I concluded it) and category `capability` (it is about
what something can do). Keep these separate.

### Certainty vs. Evidence

Certainty is confidence in the claim right now (0 to 1). Evidence is how many
times the belief has been confirmed. A single strong confirmation can set high
certainty. Many weak confirmations accumulate evidence. Both affect recall
scoring and flag priority differently.

## The Read Surface

All queries are deterministic, require no LLM, and carry transparency metadata.

| Function | Returns |
|----------|---------|
| `read.recall(db, query, options?)` | Ranked active beliefs by IDF-weighted lexical match and character-trigram similarity |
| `read.listQueryAliases(db)` | Query aliases sorted by term and alias, with creation times |
| `read.getBeliefDetail(db, beliefId)` | One belief with certainty, freshness, strength, lineage depth, proximity, version diff |
| `read.getBeliefLineage(db, beliefId)` | Full chain of predecessors and successors |
| `read.listFlags(db, now?)` | Beliefs needing attention with reason codes and priority scores |
| `read.getStatus(db, now?)` | Portfolio state: integrity, distributions, averages |
| `read.listLog(db, limit?)` | Recent activity: remembers, confirms, revisions, forgets, merges |
| `read.getTrends(db)` | Growing categories, calibration alerts, revision patterns |
| `read.listBeliefProximity(db, beliefId)` | Active beliefs near a given belief by character-trigram vectors |

### Recall options

```ts
read.recall(db, 'deployment process', {
  limit: 10,
  minScore: 0.1,
  category: 'procedure',
  source: 'explicit',
});
```

Category and source filters narrow the candidate set before scoring. The
`minScore` threshold controls the quality cutoff.

## The Write Surface

Belief writes return the mutated record with derived state already computed.

| Function | What it does |
|----------|--------------|
| `write.addQueryAlias(db, term, alias, options?)` | Add a directed query alias idempotently; optional `now` sets its creation time. Returns void. |
| `write.removeQueryAlias(db, term, alias)` | Remove a query alias; returns whether a pair was removed. |
| `write.remember(db, input, options?)` | Create a new belief. Returns the belief plus proximity matches. |
| `write.confirmBelief(db, beliefId, options?)` | Reinforce an existing belief. Certainty rises via EMA, evidence increments, `verifiedAt` refreshes. |
| `write.correctBelief(db, beliefId, input, options?)` | Create a successor belief and supersede the old one. Returns the new belief, the superseded id, and proximity. |
| `write.mergeBeliefs(db, input, options?)` | Consolidate multiple beliefs into one richer successor. |
| `write.forgetBelief(db, beliefId, options?)` | Supersede a belief out of active recall. Audit trail preserved. Optional `successorId` for directed supersession. |
| `write.deleteBelief(db, beliefId)` | Permanently destroy a belief and its lineage chain. No trace remains. |
| `write.deferBelief(db, beliefId, deferredUntil, options?)` | Postpone flag eligibility until a future timestamp. No other state changes. |
| `write.dismissProximityPair(db, beliefA, beliefB, options?)` | Record that two beliefs are not meaningfully related. Uses exponential backoff. |

### Remember input

```ts
write.remember(db, {
  claim: 'The billing API has a 5-second timeout',
  source: 'observed',
  category: 'fact',
  provenance: 'incident-2024-11',
});
```

The `certainty` field is optional — it defaults to the source-weighted value
(`explicit` = 0.9, `observed` = 0.8, `distilled` = 0.6, `inferred` = 0.5).
Only override it when you have a specific reason.

### Correct input

```ts
write.correctBelief(db, oldBeliefId, {
  claim: 'The billing API has a 10-second timeout',
  source: 'observed',
  certainty: 0.85,
});
```

The replacement can change the claim, source, category, and certainty. The old
belief is superseded. Lineage records what changed and when.

### Merge input

```ts
write.mergeBeliefs(db, {
  beliefIds: [12, 34],
  claim: 'SQLite supports databases up to 281TB with WAL mode for concurrent reads',
});
```

When called with a `successorId` instead of a new claim, the existing belief
becomes the winner and the others are superseded to it.

### Forget with directed supersession

```ts
write.forgetBelief(db, weakerBeliefId, {
  successorId: strongerBeliefId,
});
```

This is how you express "belief A already covers belief B" without creating a
new entry.

## Human Operating Loop

The direct-code operating loop is:

1. **Capture** beliefs as they arise — one claim per belief, honest source.
2. **Search before creating** to avoid duplicates — `read.recall()` first.
3. **Confirm** beliefs when evidence accumulates — `write.confirmBelief()`.
4. **Correct** beliefs when understanding changes — `write.correctBelief()`.
5. **Process flags** periodically — `read.listFlags()` drives the maintenance
   queue.
6. **Inspect** before acting — `read.getBeliefDetail()` gives full context.
7. **Check status** to monitor health — `read.getStatus()` shows integrity.
8. **Review trends** for systemic patterns — `read.getTrends()` catches
   calibration drift.

## 1. Capture Beliefs Honestly

When new information arrives, decide whether it is a belief worth storing.

Split compound claims: "The API uses REST and requires VPN access" becomes two
separate beliefs, each independently confirmable.

Choose the strongest honest source:

| Source | When to use |
|--------|------------|
| `explicit` | The person directly stated this |
| `observed` | You saw this behavior or evidence |
| `distilled` | You extracted this from a conversation, document, or session |
| `inferred` | You concluded this from indirect evidence |

```ts
write.remember(db, {
  claim: 'The frontend will use React',
  source: 'explicit',
  category: 'fact',
  provenance: 'kickoff-meeting-2025-03',
});
```

Human habit:

- one claim per belief
- honest source
- use provenance to record where it came from
- do not inflate certainty

## 2. Search Before Creating

Before adding a new belief, check whether it already exists:

```ts
const existing = read.recall(db, 'frontend framework', { minScore: 0 });
```

If a match exists: confirm it (same meaning) or correct it (updated meaning).
Do not create a duplicate.

```ts
// Same meaning — reinforce
write.confirmBelief(db, existingBeliefId);

// Updated meaning — supersede
write.correctBelief(db, existingBeliefId, {
  claim: 'The frontend will use Svelte',
});
```

The `remember` function returns proximity matches in the result. If
`result.proximity` is non-empty, inspect the matches before moving on.

## 3. Confirm When Evidence Accumulates

Each confirmation strengthens the belief through exponential moving average:

```ts
write.confirmBelief(db, beliefId);
```

Certainty rises toward the ceiling (`0.99`). Evidence increments. `verifiedAt`
refreshes, resetting the freshness clock. A belief confirmed 4 times decays at
half the rate. A belief confirmed 16 times decays at a quarter the rate.

Human habit:

- confirm when you see the same evidence again
- do not confirm automatically just to boost certainty
- each confirmation should represent a genuine re-observation

## 4. Correct When Understanding Changes

When the claim is no longer accurate, correct rather than delete:

```ts
write.correctBelief(db, oldBeliefId, {
  claim: 'The team deploys on Thursdays, not Fridays',
  source: 'observed',
});
```

The old belief is superseded. The new belief enters with fresh certainty. The
lineage chain records what was believed before and when it changed. The version
diff is available through `read.getBeliefDetail()`.

Human habit:

- prefer correct over delete
- correct preserves the epistemic record
- delete destroys it

## 5. Process Flags Periodically

Flags are the maintenance surface. They tell you what needs attention and why.

```ts
const flags = read.listFlags(db);
```

Each flag carries reason codes and a review priority. The reason codes tell you
*why* the belief surfaced:

| Code | Meaning | Typical action |
|------|---------|---------------|
| `stale` | Freshness below threshold | Confirm if still valid, correct if changed, forget if irrelevant |
| `fading` | Freshness declining | Same as stale, but less urgent |
| `single_evidence` | Only confirmed once | Confirm with genuine re-observation or defer |
| `unstable` | Lineage depth exceeds threshold | Inspect why it was revised so often |
| `low_trust` | Source is inferred or distilled | Confirm with stronger evidence |
| `gap` | Category underrepresented | Consider capturing beliefs in the thin category |

Flags respect `deferredUntil` — deferred beliefs do not appear until their
deferral expires.

Human habit:

- process flags weekly
- inspect before acting — `read.getBeliefDetail()` first
- choose the right verb for the situation
- do not blanket-confirm to clear the queue

## 6. Inspect Before Acting

Before revising a belief, get full context:

```ts
const detail = read.getBeliefDetail(db, beliefId);
```

This returns:

- certainty, freshness, strength tier, evidence count
- source, category, provenance
- lineage depth
- proximity matches (nearby active beliefs)
- version diff (if superseded or superseding)

Proximity matches are the overlap detection surface. If a nearby belief is a
genuine duplicate, merge or forget one. If the pair is genuinely distinct,
dismiss it:

```ts
write.dismissProximityPair(db, beliefA, beliefB);
```

## 7. Monitor Health

```ts
const status = read.getStatus(db);
```

Key fields:

- `integrity` — percentage of active beliefs in the Strong tier. Above 70% is
  healthy. Below 50% needs immediate attention.
- `strengthCounts` — how many beliefs are strong, fading, or faint.
- `certaintyDistribution` — spread of confidence levels.
- `evidenceDistribution` — how well-confirmed the portfolio is.
- `sourceCounts` — balance between explicit, observed, distilled, and inferred.
- `categoryCounts` — balance across preference, fact, procedure, capability,
  custom.

Human habit:

- check status after maintenance passes
- watch for declining integrity as a signal that flags are accumulating
- watch for imbalanced source counts as a signal that too many beliefs are
  inferred

## 8. Review Trends

```ts
const trends = read.getTrends(db);
```

Key fields:

- `growingCategories` — which categories are gaining beliefs fastest.
- `calibrationAlerts` — warnings when high-certainty beliefs are frequently
  revised, signaling systematic overconfidence.
- `revisedHighCertaintyCount` — how many confident beliefs were corrected.
- `repeatedlyRevisedCount` — how many beliefs have unstable revision history.

If calibration alerts appear repeatedly, lower your default certainty for the
problematic source or category combination.

## Verbs At A Glance

| Verb | Function | When to use |
|------|----------|-------------|
| Remember | `write.remember()` | New proposition enters the Codex |
| Confirm | `write.confirmBelief()` | Same evidence seen again |
| Correct | `write.correctBelief()` | Understanding changed — supersede with replacement |
| Merge | `write.mergeBeliefs()` | Two beliefs consolidate into a richer successor |
| Forget | `write.forgetBelief()` | Belief exits active recall — audit trail preserved |
| Delete | `write.deleteBelief()` | Hard erasure — no trace remains |
| Defer | `write.deferBelief()` | Postpone flag eligibility until a future date |
| Dismiss | `write.dismissProximityPair()` | Suppress a false-positive proximity pair |

## What Good Usage Looks Like

Good usage:

- one claim per belief, honestly sourced
- search before creating to avoid duplicates
- correct and confirm regularly to keep the active set honest
- process flags before they accumulate
- use lineage as a growth record, not a failure trail
- check status and trends for systemic health

Bad usage:

- compound claims bundled into single beliefs
- inflated sources to boost certainty artificially
- blanket-confirming flags without genuine re-evaluation
- deleting beliefs instead of correcting to avoid lineage
- ignoring proximity warnings after captures
- never processing flags

## Where To Go Next

- Use [`entities/`](entities/) for detailed entity descriptions.
- Use [`README.md`](README.md) for architecture and mechanics.
- Use [`LLM.md`](LLM.md) when building a harness around `soul`, `tools`, and
  `skills`.

## CLI Reference

```text
ghostpaw-codex search <query> [--claims] [--limit N --min-score N --category C --source S]
ghostpaw-codex review <flags|status|log|trends> [--limit N --now N]
ghostpaw-codex belief add <claim> --source S --category C [--certainty N --provenance P]
ghostpaw-codex belief show <beliefId> [<beliefId>...]
ghostpaw-codex show <beliefId> [<beliefId>...]
ghostpaw-codex belief retire <beliefId>
ghostpaw-codex belief confirm|correct|forget|defer <beliefId> [flags]
ghostpaw-codex belief merge <beliefIds...> [flags]
ghostpaw-codex proximity dismiss <beliefA> <beliefB>
ghostpaw-codex mcp|skill|tools|describe|call|completions|version|help
```

`show` and `get` are aliases for `belief show`. With several ids, JSON
returns ordered `data.beliefs` entries containing `{detail, lineage}` or
`{id, error}`. Missing ids produce exit 3 and keep the other results.
Search hits are in `data.results`. In plain output, `search -q` prints one id
per line. With or without `-q`, `search --claims` prints `id | score | claim`
using the relevance score (`recallScore`) to two decimal places and up to 200
characters of the claim on one line. With `--json` or `GHOSTPAW_OUTPUT=json`,
`--claims` leaves results unchanged and `-q` suppresses notices on stderr.

Use `belief import @path` for JSON arrays or JSON Lines. Each item requires
`claim`, `category` and `source`. Valid categories are `preference`, `fact`,
`procedure`, `capability` and `custom`. Valid sources are `explicit`, `observed`,
`distilled` and `inferred`. For a `prediction` category, consider `custom`.
For an `external` source, consider `inferred` or use `observed` for first-hand
observations. Both foreign values fail validation. Import errors identify
the item index and roll back the batch.

Global flags can appear anywhere: `--db <path>`, `--json`, `--quiet`,
`--compact`, `--help`/`-h`, `--version`/`-V`/`-v`, `--no-color`.
`NO_COLOR` is accepted; output uses no terminal colors.
Noun-verb commands print short text by default, including when stdout is piped.
Search and review lists show one belief per line: `id  claim  [certainty source strength]`.
Flags append reason codes; the log shows `id  type  claim`. Add, show, correct and
merge show aligned detail fields and nearby beliefs. Status and trends show
aligned `key: value` lines. `--json` prints the full tool result and `--compact`
removes JSON indentation. Legacy tool invocation keeps its JSON output.
In plain mode, `--quiet` prints only result ids for search, review flags and log, and the affected
belief id for writes; status, trends and version print nothing.

Use `help belief`, `belief --help` or `belief correct --help` for schema-derived
help. Each revision verb accepts only the flags it uses. Correction takes
`--claim`; forgetting also accepts `--successor-id`. Deferral accepts
`--deferred-until` as YYYY-MM-DD, DD.MM.YYYY, today, tomorrow, +3d, an ISO
date-time with timezone, or epoch milliseconds. Calendar dates resolve to local
end of day and must be in the future.
Array flags repeat, kebab-case flags map to schema properties, and values are literal, including leading `@`. Use JSON stdin (`-`) for long input. `--` ends flags. A positional `-`, or piped stdin
with no arguments, reads a JSON object; explicit flags override its fields.
Database selection uses `--db`, `GHOSTPAW_CODEX_DB`, then `~/.ghostpaw/codex.db`.
Top-level help shows the resolved path. Version output starts with
`ghostpaw-codex` and identifies binary target, npm or library execution.

`ghostpaw-codex skill` prints the full skill reference. Use
`ghostpaw-codex skill --list` to list workflow guides and
`ghostpaw-codex skill capture-beliefs-well` to read a guide. `skill --help`
shows these forms; unknown guide names include a suggestion.

| Exit | Noun-verb result |
|---|---|
| 0 | Success, including no_op |
| 1 | Tool error |
| 2 | Usage or schema error |
| 3 | Clarification needed or not found |
| 4 | Conflict or version mismatch |
| 70 | Internal error |

Errors and recovery hints go to stderr. Clarification prints the question and missing flags to stderr. With `--json`, usage and internal errors also print
`{ok:false,error:{code,message}}` to stdout. Tool results retain their full
shape. Legacy `tools [--json]`, `describe <tool>`, `call <tool> [JSON|-]`
and `<tool_name> --parameter value` keep their existing exit codes.
`completions bash`, `completions zsh` and `completions fish` print shell scripts.

```sh
ghostpaw-codex belief add "Deploys go out on Tuesdays" --source explicit --category procedure
```

```sh
ghostpaw-codex search "when do we deploy" --json | jq '.data.results'
```

```sh
printf '%s' '{"beliefId":1}' | ghostpaw-codex belief show - --json
```


See [installation instructions](../README.md#install).

## Query aliases

Search is lexical: FTS5 bm25 plus hashed character-trigram similarity, with
IDF-like token weighting and a 55% relative cutoff. It does not provide semantic
understanding. In corpora of at least 20 active beliefs, queries matching only common terms return at most three results
with a `partial_match` warning.

Aliases are off by default (the table starts empty). Add directed, one-hop aliases
when query vocabulary differs from stored claims:

```sh
ghostpaw-codex alias add class warrior
ghostpaw-codex alias list
ghostpaw-codex alias remove class warrior
```

The library equivalents are `write.addQueryAlias(db, term, alias, options?)`,
`write.removeQueryAlias(db, term, alias)` (returns whether removed), and
`read.listQueryAliases(db)` (sorted `{ term, alias, createdAt }` records).
Both words are normalized with `normalizeClaim` and must be distinct single words.
Adding an existing pair preserves its creation time; `options.now` sets the time
on first insertion. Expansion is deduplicated and never follows alias chains;
the query vector uses the original query.

### Retest compatibility details

`ghostpaw-codex belief --help` lists only belief commands. Deferral help displays
its CLI value as a string date, while MCP and library timestamps remain numbers.
`review flags --now +8d`, `--now 2026-11-10` and `--now 0` work; review accepts
historical dates too. Calendar dates mean local end of day. Merging into an
existing `--successor-id` does not require a redundant claim.

CLI and MCP reads open existing files read-only. Writes and `ghostpaw-codex migrate`
use WAL and report schema upgrades on stderr. Reads use an existing WAL index
when available. For a database without journal sidecars, a read takes an in-memory
snapshot and checks that the source stayed stable during the copy. Memory use for
that operation scales with database size. With `--json`, migration returns
`{ "ok": true, "before": N, "after": M }` with the SQLite schema versions.
New database files created by the CLI or MCP use mode `0600`; newly created
parent directories use `0700`. Existing file permissions remain unchanged.
Belief detail and JSON output include the accumulated `provenanceSources` list.
Use it instead of the legacy single `provenance` field to inspect all origins.
See [source history and upgrades](entities/BELIEFS.md#source-history-and-upgrades)
for correction, merge and legacy duplicate migration behavior.


`review duplicates` suggests only pairs with the same normalized colon prefix or leading entity by default (case-insensitive, including multiword and hyphenated prefixes). Unprefixed claims pair with other unprefixed claims. Use `review duplicates --cross-entity` (`crossEntity: true` in `review_codex`) to include pairs across entities as before. Suggestions do not change beliefs; inspect each pair before merging or forgetting.

Belief JSON keeps the existing `strength` display tier and adds `integrityTier`, the certainty-only tier used by `review status`. Display `strength` is `strong` when certainty >= 0.4 and freshness >= 0.7; otherwise it falls back to the certainty tier. Thus certainty >= 0.7 always displays `strong`, even when stale. `integrityTier` is `strong` at certainty >= 0.7, `fading` at >= 0.4, otherwise `faint`. Integrity counts strong active beliefs divided by all active beliefs. Human `belief show` labels these as `display strength` and `integrity tier`; a fresh inferred belief at certainty 0.5 can display strong while its integrity tier is fading.

When running the CLI or MCP server from a sandboxed Codex CLI job (`codex exec -s workspace-write`), put the database inside the working directory, for example `ghostpaw-codex --db ./codex.db review status`. An external DB folder needs an added writable root: `codex exec -s workspace-write --add-dir /path/to/db-folder ...`. Otherwise SQLite cannot open the database and the CLI exits with code 70.
