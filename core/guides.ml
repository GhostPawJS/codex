(** Workflow guides: prose shown by [skill <name>] and exported as [skills]. *)

type t = { name : string; description : string; content : string }

let search_and_retrieve_beliefs =
  {
    name = "search-and-retrieve-beliefs";
    description =
      {js|Find relevant beliefs by natural-language query, then inspect exact candidates in detail without scanning the whole codex.|js};
    content =
      {js|# Search And Retrieve Beliefs

Primary tools:
- `search_codex`
- `inspect_codex_item`
- `review_codex`

Goal:
- Retrieve current beliefs about a topic efficiently, using ranked recall instead of loading everything.

When to use:
- You need to know what the Codex already holds about a topic before acting.
- You want to check whether a belief already exists before creating a new one.
- A user or agent asks a question that stored beliefs might answer.

When not to use:
- You already have a specific belief id and just need its detail — go straight to `inspect_codex_item`.
- You need a structured maintenance surface — use `review_codex` instead.

Step-by-step sequence:
1. Use `search_codex` with a descriptive natural-language query. Add `category` or `source` filters when you know the belief type.
2. If the result contains an `no_match` warning, the Codex has nothing on this topic. Consider whether to capture a new belief or try a broader query.
3. For each top candidate, read the recall score, certainty, evidence count, and strength tier to judge trustworthiness.
4. Use `inspect_codex_item` on the highest-ranked result when you need full detail: lineage, proximity, version diff.
5. Only drill into lineage or proximity when the detail reveals supersession history or nearby conflicts that affect the decision.
6. If the search results feel incomplete, use `review_codex` with `view: "status"` to see how large the codex is and whether the query topic is underrepresented.

Validation checks:
- The recall results include beliefs you expected to find.
- High-confidence well-confirmed beliefs rank above single-evidence inferred ones.
- Inspected detail matches what the recall score suggested about the belief's reliability.

Pitfalls:
- Do not rely on search alone when the codex is empty or very small — check status first.
- Do not skip inspection when a recalled belief is about to drive an important decision.
- Do not assume recall results are exhaustive; the scoring threshold filters weak matches.

Tips and tricks:
- Use `minScore: 0` during exploration to see everything, then tighten the threshold for production queries.
- Category-filtered search is powerful for use cases like retrieving all active preferences or procedures.
- The `next` hints in the search result suggest which beliefs to inspect first.

Tool calls to prefer:
- `search_codex` for discovery
- `inspect_codex_item` for exact detail
- `review_codex` with `status` when context about overall codex size is needed

Related skills:
- `capture-beliefs-well`
- `handle-ambiguous-belief-updates`|js};
  }

let capture_beliefs_well =
  {
    name = "capture-beliefs-well";
    description =
      {js|Capture one belief per claim with correct source, category, and certainty, always searching first to avoid duplicates.|js};
    content =
      {js|# Capture Beliefs Well

Primary tools:
- `search_codex`
- `remember_belief`
- `revise_belief`

Goal:
- Add new beliefs that are atomic, correctly classified, and not duplicates of existing knowledge.

When to use:
- New information arrives that should be stored in the Codex.
- A user states a preference, a fact is observed, a procedure is distilled, or a conclusion is inferred.

When not to use:
- The information reinforces something already held — use `revise_belief` with `confirm` instead.
- The information corrects something already held — use `revise_belief` with `correct` instead.

Step-by-step sequence:
1. Split compound claims into separate atomic propositions. Each belief should carry one testable assertion.
2. Choose the strongest honest source: `explicit` if stated, `observed` if seen, `distilled` if extracted, `inferred` if concluded.
3. Choose the narrowest fitting category: `preference`, `fact`, `procedure`, `capability`, or `custom`.
4. Use `search_codex` with the candidate claim as the query to check for existing beliefs on the same topic.
5. If a strong match exists: use `revise_belief` with `confirm` (same meaning) or `correct` (updated meaning) instead of creating a duplicate.
6. If no match exists: use `remember_belief` with the claim, source, and category.
7. Check the `partial_match` warning in the response. If nearby beliefs are flagged, inspect them before proceeding.
8. If the proximity match is a genuine near-duplicate, consider merging or dismissing the pair immediately.

Validation checks:
- The newly created belief appears in search results for its topic.
- No `partial_match` warning was ignored without inspection.
- The source and category match the real evidence quality and claim type.

Pitfalls:
- Do not combine multiple propositions into one belief claim.
- Do not use `explicit` as a default when the real source is `inferred` or `distilled`.
- Do not skip the search step — duplicates degrade integrity and waste maintenance effort.
- Do not ignore proximity warnings; they exist to catch overlaps at creation time.

Tips and tricks:
- Use `provenance` to record where the information came from (session id, URL, meeting name).
- Only override `certainty` when you have a specific reason; source-weighted defaults are usually correct.
- After capturing, the `next` hints in the result guide you to inspect the new belief or search for overlap.

Tool calls to prefer:
- `search_codex` before capture
- `remember_belief` for the actual creation
- `revise_belief` with `confirm` or `correct` when an existing belief already covers the topic

Related skills:
- `search-and-retrieve-beliefs`
- `resolve-near-duplicate-beliefs`
- `batch-ingest-with-deduplication`|js};
  }

let review_flags_batch =
  {
    name = "review-flags-batch";
    description =
      {js|Process a queue of flagged beliefs, triaging each by its reason code with the right revision verb.|js};
    content =
      {js|# Review Flags Batch

Primary tools:
- `review_codex`
- `inspect_codex_item`
- `revise_belief`
- `dismiss_proximity`

Goal:
- Work through the flag queue systematically, making the smallest honest revision per belief to restore codex integrity.

When to use:
- Regular maintenance is due (daily, weekly, or after a batch of changes).
- Integrity has dropped and flags are accumulating.

When not to use:
- You are looking for a specific belief by topic — use `search_codex` instead.
- You are responding to one specific known belief — go straight to `inspect_codex_item`.

Step-by-step sequence:
1. Use `review_codex` with `view: "flags"` to load the current flag queue.
2. For each flagged belief, read the `reasonCodes` array to understand why it surfaced.
3. Use `inspect_codex_item` on the belief to see full detail, lineage, and proximity before acting.
4. Choose the right verb based on the reason code:
   - `stale` or `fading`: confirm if still valid, correct if the claim has changed, forget if irrelevant.
   - `single_evidence`: confirm to add evidence, or defer if verification is not possible yet.
   - `low_trust`: confirm with stronger evidence, correct with upgraded source, or forget if unreliable.
   - `unstable`: inspect lineage to understand why revision depth is high, review the correction history. Confirm and correct do not clear this history-derived flag; defer only hides it until expiry.
   - `gap`: note the category imbalance and consider whether missing beliefs should be captured.
5. If `inspect_codex_item` reveals proximity matches, evaluate whether the flagged belief overlaps with a neighbor. Use `dismiss_proximity` for false positives.
6. After processing the batch, use `review_codex` with `view: "status"` to confirm integrity has improved.

Validation checks:
- The flag queue is smaller after the batch.
- Integrity has risen or stabilized.
- No belief was confirmed without genuine re-evaluation.

Pitfalls:
- Do not confirm every flagged belief automatically just to clear the queue.
- Do not forget beliefs that might still be valid just because they are old.
- Do not skip inspection before acting — the reason code alone is not enough context.
- Do not ignore proximity matches that appear during inspection.

Tips and tricks:
- Process highest-priority flags first; `reviewPriority` already ranks them.
- Beliefs with multiple stacked reason codes are the most urgent.
- Defer is a legitimate action when judgment depends on a future outcome.

Tool calls to prefer:
- `review_codex` with `flags` for the queue and `status` for the result
- `inspect_codex_item` before every revision
- `revise_belief` with the per-code verb
- `dismiss_proximity` for false positive proximity pairs

Related skills:
- `process-stale-beliefs`
- `defer-beliefs-pending-outcomes`
- `diagnose-declining-integrity`|js};
  }

let resolve_near_duplicate_beliefs =
  {
    name = "resolve-near-duplicate-beliefs";
    description =
      {js|Decide whether two proximate beliefs are duplicates, successors, complementary, or genuinely distinct, then act accordingly.|js};
    content =
      {js|# Resolve Near Duplicate Beliefs

Primary tools:
- `inspect_codex_item`
- `revise_belief`
- `dismiss_proximity`

Goal:
- Resolve every proximity pair into one of four outcomes: supersede, correct, merge, or dismiss.

When to use:
- A `partial_match` warning appeared after `remember_belief`.
- `inspect_codex_item` shows proximity matches for a belief.
- Two beliefs keep surfacing together in recall results for the same query.

When not to use:
- The two beliefs are about clearly different topics and proximity has not flagged them.
- You are resolving a flag for reasons other than overlap.

Step-by-step sequence:
1. Use `inspect_codex_item` on the first belief to see its full detail and proximity list.
2. Use `inspect_codex_item` on the second belief to compare claims, certainty, evidence, and source.
3. Decide which case applies:
   - **Identical meaning**: use `revise_belief` with `action: "forget"` on the weaker one, setting `successorId` to the stronger one.
   - **One replaces the other**: use `revise_belief` with `action: "correct"` on the older one, providing the updated claim.
   - **Complementary details**: use `revise_belief` with `action: "merge"` passing both ids and a combined claim.
   - **Genuinely distinct**: use `dismiss_proximity` to suppress the pair with exponential backoff.
4. After the action, verify the result: check that supersession landed correctly or that the dismissal was recorded.

Validation checks:
- Only one active belief remains for the same proposition (for duplicate/replacement cases).
- The merged belief captures the essential information from both sources.
- Dismissed pairs no longer appear in proximity results until the backoff expires.

Pitfalls:
- Do not merge beliefs that are about different things just because they are topically near.
- Do not forget a belief without setting `successorId` when a clear winner exists.
- Do not dismiss a pair that is a genuine conflict or duplication.
- Do not skip inspection of both beliefs before deciding.

Tips and tricks:
- The belief with higher evidence and certainty is usually the better survivor.
- If both beliefs add unique value, merge is better than choosing one arbitrarily.
- Dismiss is cheap — false positives in proximity cost one call with exponential backoff.

Tool calls to prefer:
- `inspect_codex_item` on both beliefs
- `revise_belief` with `forget`, `correct`, or `merge` depending on the case
- `dismiss_proximity` for genuinely distinct pairs

Related skills:
- `capture-beliefs-well`
- `dismiss-false-proximity-pairs`
- `direct-supersession-between-beliefs`|js};
  }

let correct_belief_lineage_honestly =
  {
    name = "correct-belief-lineage-honestly";
    description =
      {js|Use correct instead of forget-and-remember so lineage preserves what changed, when, and why.|js};
    content =
      {js|# Correct Belief Lineage Honestly

Primary tools:
- `inspect_codex_item`
- `revise_belief`

Goal:
- Preserve epistemic history through lineage so future inspection shows what was believed before and what replaced it.

When to use:
- Understanding has changed and the old claim is no longer accurate.
- A belief needs an updated claim, upgraded source, or recalibrated certainty.

When not to use:
- The belief is still accurate and just needs reinforcement — use `confirm` instead.
- The belief should exit active recall entirely — use `forget` instead.

Step-by-step sequence:
1. Use `inspect_codex_item` on the belief to see the current claim, certainty, source, and existing lineage.
2. Use `revise_belief` with `action: "correct"` and the replacement `claim`. Optionally update `source`, `category`, or `certainty` if those also changed.
3. Check the response: the result includes the new belief id, the `supersededId`, and proximity matches for the corrected version.
4. If the correction reveals new proximity conflicts, evaluate them before continuing.

Validation checks:
- The old belief is now superseded and no longer appears in active recall.
- The new belief carries the updated claim at the expected certainty.
- Inspecting the new belief shows a version diff between old and new claims.
- Lineage depth increased by one.

Pitfalls:
- Do not delete the old belief and remember a new one — that destroys lineage.
- Do not use forget followed by remember as a workaround for correction.
- Do not correct a belief that is already superseded; locate the current active version first.

Tips and tricks:
- The version diff in `inspect_codex_item` shows exactly what changed — useful for auditing later.
- If only the source needs upgrading (same claim, stronger evidence), correct with the same claim text but a different source.
- Lineage chains become valuable narrative artifacts over time.

Tool calls to prefer:
- `inspect_codex_item` before correction
- `revise_belief` with `action: "correct"` for the actual change

Related skills:
- `upgrade-source-evidence`
- `handle-ambiguous-belief-updates`|js};
  }

let handle_ambiguous_belief_updates =
  {
    name = "handle-ambiguous-belief-updates";
    description =
      {js|Choose the right verb when new information collides with an existing belief: confirm, correct, merge, forget-with-successor, or dismiss.|js};
    content =
      {js|# Handle Ambiguous Belief Updates

Primary tools:
- `search_codex`
- `inspect_codex_item`
- `revise_belief`
- `dismiss_proximity`

Goal:
- Pick the single least-distorted mutation when a new claim overlaps with something already in the Codex.

When to use:
- New information arrives that relates to an existing belief but the right action is not obvious.
- A `partial_match` warning appeared during capture.
- Recall returned multiple beliefs on the same topic with different claims.

When not to use:
- The situation is clearly a fresh topic with no existing overlap.
- You already know exactly which verb to use.

Step-by-step sequence:
1. Use `search_codex` to find the existing belief that overlaps with the new information.
2. Use `inspect_codex_item` on the existing belief to understand its full context: certainty, evidence, source, lineage, proximity.
3. Apply the decision tree:
   - **Unchanged meaning**: use `revise_belief` with `action: "confirm"` to reinforce the existing belief.
   - **Replacement**: use `revise_belief` with `action: "correct"` providing the updated claim.
   - **Overlapping details**: use `revise_belief` with `action: "merge"` to consolidate both into a richer successor.
   - **Outdated old belief**: use `revise_belief` with `action: "forget"` and `successorId` pointing to the better active belief.
   - **Genuinely unrelated**: use `dismiss_proximity` if the overlap is only topical, not semantic.
4. After acting, verify the result matches the intended outcome.

Validation checks:
- Only one active belief remains for each distinct proposition.
- The chosen verb preserved lineage honestly.
- No genuine duplicates were left unresolved.

Pitfalls:
- Do not default to creating a new belief when an existing one should be revised.
- Do not choose forget without a successor when a clear winner exists.
- Do not guess between merge and correct; inspect both claims carefully.
- Do not merge beliefs that are about different things.

Tips and tricks:
- When in doubt between confirm and correct, ask: did the *claim* change, or just the confidence?
- When in doubt between merge and forget-with-successor, ask: does the losing belief add unique information?
- The decision tree is not about the new information alone — it depends on the existing belief's state too.

Tool calls to prefer:
- `search_codex` for finding the overlap
- `inspect_codex_item` for full context
- `revise_belief` with the appropriate action
- `dismiss_proximity` for false overlaps

Related skills:
- `resolve-near-duplicate-beliefs`
- `correct-belief-lineage-honestly`
- `direct-supersession-between-beliefs`|js};
  }

let process_stale_beliefs =
  {
    name = "process-stale-beliefs";
    description =
      {js|Refresh or forget beliefs whose freshness has dropped too far, using flags to identify them and the right verb to resolve each.|js};
    content =
      {js|# Process Stale Beliefs

Primary tools:
- `review_codex`
- `inspect_codex_item`
- `revise_belief`

Goal:
- Prevent beliefs from silently rotting by processing stale and fading flags before integrity degrades further.

When to use:
- Flags show beliefs with `stale` or `fading` reason codes.
- Integrity has been declining because unconfirmed beliefs are accumulating.
- A periodic freshness pass is due.

When not to use:
- The belief is flagged for reasons other than staleness (use the general `review-flags-batch` skill).
- You are looking for a specific belief — use search instead.

Step-by-step sequence:
1. Use `review_codex` with `view: "flags"` to load the current queue.
2. Filter attention to beliefs with `stale` or `fading` reason codes.
3. For each stale belief, use `inspect_codex_item` to see the full detail and decide:
   - If the claim is still valid: use `revise_belief` with `action: "confirm"` to refresh it.
   - If the claim has changed: use `revise_belief` with `action: "correct"` with the updated claim.
   - If the claim is no longer relevant: use `revise_belief` with `action: "forget"`.
4. After processing, use `review_codex` with `view: "status"` to verify integrity has improved.

Validation checks:
- The processed beliefs no longer appear in the flag queue.
- Confirmed beliefs show refreshed `verifiedAt` and incremented evidence.
- Corrected beliefs show proper lineage with version diff.
- Integrity has risen.

Pitfalls:
- Do not confirm stale beliefs automatically without re-evaluating whether the claim still holds.
- Do not forget beliefs that are merely old if they are still accurate.
- Do not ignore stale beliefs indefinitely — they drag down integrity over time.

Tips and tricks:
- Beliefs with high evidence that have gone stale are often safe to confirm — they were well-established.
- Beliefs with evidence 1 and source `inferred` that are stale often deserve extra scrutiny.
- Batch stale processing works well as a weekly ritual.

Tool calls to prefer:
- `review_codex` with `flags` and `status`
- `inspect_codex_item` for detail before action
- `revise_belief` with `confirm`, `correct`, or `forget`

Related skills:
- `review-flags-batch`
- `diagnose-declining-integrity`|js};
  }

let run_calibration_pass =
  {
    name = "run-calibration-pass";
    description =
      {js|Detect and respond to systematic overconfidence by inspecting calibration alerts and high-certainty revision patterns in trends.|js};
    content =
      {js|# Run Calibration Pass

Primary tools:
- `review_codex`
- `inspect_codex_item`

Goal:
- Determine whether certainty estimates are systematically too high by analyzing how often high-certainty beliefs get revised.

When to use:
- `review_codex` with `view: "trends"` shows calibration alerts.
- High-certainty beliefs are frequently being corrected after short periods.
- You want to assess whether source weights or certainty defaults need adjustment.

When not to use:
- The codex is new and has too few beliefs to show meaningful patterns.
- You need to fix a specific belief rather than assess a systemic pattern.

Step-by-step sequence:
1. Use `review_codex` with `view: "trends"` to load calibration alerts and revision statistics.
2. Read `revisedHighCertaintyCount` and `repeatedlyRevisedCount` to assess the scope of the problem.
3. For each calibration alert, use `inspect_codex_item` on the revised beliefs to see the version diff: what was the original claim and certainty, and what replaced it?
4. Look for patterns: are overconfident beliefs concentrated in a specific source (e.g., all `inferred`) or category (e.g., all `capability`)?
5. Adjust future capture behavior: enter beliefs at lower certainty for the problematic source/category combinations.
6. If a currently active belief still has inflated certainty from the old pattern, correct it with a more honest certainty estimate.

Validation checks:
- The trends data was actually read and analyzed, not skipped.
- Version diffs were inspected for the revised high-certainty beliefs.
- Future capture certainty adjustments are informed by the observed pattern.

Pitfalls:
- Do not treat calibration alerts as individual belief problems — they are systemic signals.
- Do not lower certainty on beliefs that were correctly entered at high confidence and held.
- Do not ignore repeated calibration alerts across multiple review cycles.

Tips and tricks:
- A small number of revised high-certainty beliefs is normal. The signal is the rate and recurrence.
- Category-specific overconfidence is common — `capability` beliefs are often overrated.
- Calibration passes are most valuable when done quarterly or after large ingestion batches.

Tool calls to prefer:
- `review_codex` with `trends`
- `inspect_codex_item` for version diffs on revised beliefs

Related skills:
- `monitor-portfolio-health`
- `diagnose-declining-integrity`|js};
  }

let defer_beliefs_pending_outcomes =
  {
    name = "defer-beliefs-pending-outcomes";
    description =
      {js|Postpone flag processing for beliefs that cannot be judged yet by deferring them until a future date.|js};
    content =
      {js|# Defer Beliefs Pending Outcomes

Primary tools:
- `review_codex`
- `revise_belief`
- `inspect_codex_item`

Goal:
- Legitimately pause flag processing for beliefs whose truth depends on a future event, without clearing the flag dishonestly.

When to use:
- A flagged belief's accuracy depends on an outcome that has not happened yet (test result, release, decision).
- You cannot confirm or correct now but you know when you will be able to.
- A belief was entered as a prediction and the verification date is in the future.

When not to use:
- You can already judge the belief — act on it with confirm, correct, or forget.
- Deferral would be used to indefinitely postpone maintenance.

Step-by-step sequence:
1. Use `review_codex` with `view: "flags"` to identify flagged beliefs pending outcomes.
2. Use `inspect_codex_item` on the belief to confirm it genuinely depends on a future event.
3. Use `revise_belief` with `action: "defer"` and a `deferUntil` timestamp set to when the outcome is expected.
4. When the deferral period expires, the belief will resurface in the flag queue.
5. At that point, use `inspect_codex_item` again and decide: `confirm` if the belief held, `correct` if the outcome changed it, or `forget` if it is no longer relevant.

Validation checks:
- The deferred belief no longer appears in the flag queue until its deferral expires.
- The deferral timestamp is realistic and not set arbitrarily far in the future.
- After the deferral lifts, the belief is processed with the right verb.

Pitfalls:
- Do not defer as a way to avoid dealing with beliefs you could judge now.
- Do not set deferral dates months in the future without a genuine reason.
- Do not forget to return to deferred beliefs when they resurface.

Tips and tricks:
- Set `deferUntil` to the earliest date when you expect the outcome, not the latest.
- Deferred beliefs with provenance (like "depends on Q3 results") are easier to revisit.
- Combine with pre-registration: capture a prediction, defer until the outcome date, then correct or confirm.

Tool calls to prefer:
- `review_codex` with `flags` to find candidates
- `revise_belief` with `action: "defer"` and `deferUntil`
- `inspect_codex_item` before and after deferral

Related skills:
- `review-flags-batch`
- `pre-register-beliefs-before-decisions`|js};
  }

let erase_beliefs_for_privacy =
  {
    name = "erase-beliefs-for-privacy";
    description =
      {js|Choose between forget (soft removal with audit trail) and retire (hard delete) based on privacy and compliance requirements.|js};
    content =
      {js|# Erase Beliefs For Privacy

Primary tools:
- `inspect_codex_item`
- `revise_belief`
- `retire_belief`
- `review_codex`

Goal:
- Remove beliefs containing sensitive or personal information, choosing the right erasure level for the situation.

When to use:
- A user requests that personal data be removed.
- Sensitive information was captured accidentally.
- Compliance requires certain data to be fully purged.

When not to use:
- The belief is merely outdated but not sensitive — use `forget` through the normal revision flow instead.
- You want to correct a belief's content — use `correct` to preserve lineage.

Step-by-step sequence:
1. Use `inspect_codex_item` on the target belief to see its lineage depth and any beliefs that superseded by or depend on it.
2. Assess the blast radius: lineage depth tells you how many related beliefs exist in the chain.
3. Choose the erasure level:
   - **Soft removal**: use `revise_belief` with `action: "forget"`. The claim exits active recall but lineage is preserved for audit.
   - **Hard erasure**: use `retire_belief`. This permanently deletes the belief and its entire lineage chain from the database.
4. After erasure, use `review_codex` with `view: "status"` to confirm belief counts changed as expected.
5. If hard erasure was used, verify the `deletedIds` in the result covers the full lineage.

Validation checks:
- The target belief is no longer retrievable via `search_codex`.
- For hard erasure, `inspect_codex_item` on the old id returns a not-found error.
- Status reflects the reduction in total beliefs.
- Lineage chain members were also removed in hard erasure.

Pitfalls:
- Do not use hard erasure when soft removal suffices — audit trails have value.
- Do not forget to check lineage depth before hard erasure; you might delete more beliefs than expected.
- Do not assume soft removal hides the claim from all surfaces — it remains in lineage but exits active recall.

Tips and tricks:
- For GDPR-style requests, hard erasure (`retire_belief`) is usually required.
- For internal hygiene where audit matters, soft removal (`forget`) is preferred.
- Always inspect before erasing — the lineage might reveal related beliefs that also need attention.

Tool calls to prefer:
- `inspect_codex_item` to assess blast radius
- `revise_belief` with `action: "forget"` for soft removal
- `retire_belief` for hard erasure
- `review_codex` with `status` to verify

Related skills:
- `resolve-near-duplicate-beliefs`
- `review-flags-batch`|js};
  }

let batch_ingest_with_deduplication =
  {
    name = "batch-ingest-with-deduplication";
    description =
      {js|High-volume capture that avoids creating duplicates by searching before each remember and resolving overlaps immediately.|js};
    content =
      {js|# Batch Ingest With Deduplication

Primary tools:
- `search_codex`
- `remember_belief`
- `revise_belief`
- `dismiss_proximity`

Goal:
- Ingest a batch of candidate beliefs efficiently while preventing duplicates and contradictions from entering the codex.

When to use:
- Importing beliefs from an external source (meeting notes, research, knowledge base migration).
- Multiple beliefs need to be captured in a single session.
- The risk of overlapping with existing beliefs is high.

When not to use:
- Capturing a single well-understood belief — use `capture-beliefs-well` directly.
- The batch is small enough (1-2 beliefs) to handle manually.

Step-by-step sequence:
1. For each candidate belief in the batch:
   a. Use `search_codex` with the candidate claim as the query.
   b. If a strong match exists: use `revise_belief` with `action: "confirm"` (same meaning) or `action: "correct"` (updated meaning).
   c. If no match exists: use `remember_belief` with the claim, source, and category.
2. After each `remember_belief`, check for `partial_match` warnings in the response.
3. If a partial match is a genuine overlap: use `revise_belief` with `action: "merge"` or `action: "forget"` with successor.
4. If a partial match is a false positive: use `dismiss_proximity` to suppress the pair.
5. After processing the full batch, use `review_codex` with `view: "status"` to verify belief counts and integrity.

Validation checks:
- No two active beliefs hold the same proposition.
- `partial_match` warnings were all addressed (either merged, superseded, or dismissed).
- Integrity has not dropped during the batch (contradictions caught inline).
- All candidates were processed — none silently dropped.

Pitfalls:
- Do not skip the search step for speed — duplicates are much more expensive to resolve later.
- Do not ignore partial match warnings during ingestion — they compound rapidly.
- Do not create all beliefs first and resolve duplicates later; handle them inline.

Tips and tricks:
- Sort the batch by topic or category before ingesting so that overlaps surface adjacently.
- Use `skipProximity: true` in the remember options if you plan to do a single proximity pass after the full batch.
- After ingestion, a single `review_codex` with `flags` will show any proximity pairs that still need resolution.

Tool calls to prefer:
- `search_codex` before every capture
- `remember_belief` for new entries
- `revise_belief` with `confirm` or `correct` for existing matches
- `dismiss_proximity` for false positives

Related skills:
- `capture-beliefs-well`
- `resolve-near-duplicate-beliefs`|js};
  }

let diagnose_declining_integrity =
  {
    name = "diagnose-declining-integrity";
    description =
      {js|Find the root cause when codex integrity is dropping by analyzing status, flags, and trends systematically.|js};
    content =
      {js|# Diagnose Declining Integrity

Primary tools:
- `review_codex`
- `inspect_codex_item`
- `revise_belief`

Goal:
- Identify and address the systemic cause of declining integrity rather than treating symptoms one belief at a time.

When to use:
- The integrity score has been dropping across review cycles.
- Flag counts are rising faster than they are being resolved.
- Status shows an unusual distribution of weak or stale beliefs.

When not to use:
- Integrity is stable and flags are manageable — standard flag processing suffices.
- You have a specific belief to fix rather than a systemic concern.

Step-by-step sequence:
1. Use `review_codex` with `view: "status"` to see integrity, strength distribution, certainty distribution, and evidence distribution.
2. Identify which area is dragging integrity down: low strength count, certainty skew, or evidence drought.
3. Use `review_codex` with `view: "flags"` to see the flag queue and identify the dominant reason codes.
4. Use `review_codex` with `view: "trends"` to check whether the problem is worsening over time (rising revisions, declining confirmations).
5. For the top-priority flagged beliefs, use `inspect_codex_item` to understand why they are flagged and what they have in common.
6. Batch-process the highest-priority flags using the right verbs: confirm, correct, forget, or defer.
7. After processing, use `review_codex` with `view: "status"` again to confirm integrity has recovered.

Validation checks:
- The root cause was identified (staleness? single-evidence? low trust?) before mass action.
- Flags were processed using the right verbs, not blanket-confirmed.
- Integrity improved after the batch.
- Trends show stabilization.

Pitfalls:
- Do not blanket-confirm all flagged beliefs to boost integrity artificially.
- Do not focus only on the highest-count reason code; check whether multiple codes overlap on the same beliefs.
- Do not skip the trends view — it shows whether this is a new problem or a chronic pattern.

Tips and tricks:
- If `strengthCounts.weak` is disproportionately high, the codex has too many low-evidence inferred beliefs.
- If `stale` is the dominant flag reason, a freshness pass is overdue.
- If `unstable` is the dominant flag reason, beliefs are being revised too frequently — look for oscillating corrections.

Tool calls to prefer:
- `review_codex` with all three views: `status`, `flags`, `trends`
- `inspect_codex_item` on representative flagged beliefs
- `revise_belief` for batch resolution

Related skills:
- `review-flags-batch`
- `process-stale-beliefs`
- `run-calibration-pass`
- `monitor-portfolio-health`|js};
  }

let upgrade_source_evidence =
  {
    name = "upgrade-source-evidence";
    description =
      {js|Promote a belief from a weaker source to a stronger one when direct evidence arrives, using correct to preserve lineage.|js};
    content =
      {js|# Upgrade Source Evidence

Primary tools:
- `inspect_codex_item`
- `revise_belief`

Goal:
- Strengthen a belief's foundation by recording when indirect evidence is replaced by direct evidence, preserving the promotion in lineage.

When to use:
- An `inferred` or `distilled` belief is now directly confirmed through observation or explicit statement.
- Evidence quality has improved and the belief should reflect the stronger source.

When not to use:
- The claim itself has changed — that is a correction, not a source upgrade.
- The belief is already at the strongest appropriate source level.

Step-by-step sequence:
1. Use `inspect_codex_item` on the current belief to see its claim, source, certainty, and evidence count.
2. Use `revise_belief` with `action: "correct"` providing:
   - The same claim text (unchanged).
   - The upgraded source (e.g., from `inferred` to `observed`, or from `distilled` to `explicit`).
   - Optionally a higher certainty if the stronger source warrants it.
3. Verify the response shows the new belief with the upgraded source.
4. Use `inspect_codex_item` on the new belief to confirm lineage shows the source promotion in the version diff.

Validation checks:
- The new belief has the upgraded source.
- Lineage shows the promotion: old source → new source with the same claim.
- Certainty reflects the new evidence quality, not the old default.

Pitfalls:
- Do not skip using `correct` and instead just confirm — confirm does not change the source.
- Do not inflate certainty beyond what the new evidence warrants.
- Do not upgrade to `explicit` when the evidence is only `observed`.

Tips and tricks:
- Source upgrades with the same claim text are visually clean in lineage — only the source changes.
- This is one of the most common post-ingestion maintenance operations.
- Combine with calibration: if inferred beliefs are frequently upgraded, future ingestion should start at higher certainty.

Tool calls to prefer:
- `inspect_codex_item` before and after
- `revise_belief` with `action: "correct"` and upgraded source

Related skills:
- `correct-belief-lineage-honestly`
- `run-calibration-pass`|js};
  }

let pre_register_beliefs_before_decisions =
  {
    name = "pre-register-beliefs-before-decisions";
    description =
      {js|Anchor beliefs with honest certainty before outcomes arrive to enable calibration tracking.|js};
    content =
      {js|# Pre-Register Beliefs Before Decisions

Primary tools:
- `remember_belief`
- `revise_belief`
- `review_codex`
- `inspect_codex_item`

Goal:
- Record what you believe before you know the outcome, enabling honest calibration and preventing hindsight bias.

When to use:
- A decision or prediction is being made and you want to track how accurate your beliefs were.
- You want to establish a baseline certainty before an event resolves.
- Calibration feedback requires pre-registered beliefs to compare against outcomes.

When not to use:
- The outcome is already known — just capture the fact directly.
- The belief does not have a clear resolution point in the future.

Step-by-step sequence:
1. Use `remember_belief` with the prediction claim, an honest certainty reflecting your current confidence, and `provenance` noting what outcome will verify this.
2. Use `revise_belief` with `action: "defer"` and `deferUntil` set to the expected outcome date.
3. When the outcome arrives and the belief resurfaces in flags:
   a. Use `review_codex` with `view: "flags"` to find the resurfaced belief.
   b. Use `inspect_codex_item` to see the original version and its certainty.
   c. If the belief held: use `revise_belief` with `action: "confirm"`.
   d. If the belief was wrong: use `revise_belief` with `action: "correct"` with what actually happened.
4. Use `review_codex` with `view: "trends"` to check whether the calibration pattern improved.

Validation checks:
- The pre-registered belief was entered before the outcome was known.
- Certainty reflects genuine pre-outcome confidence, not a hedged or inflated value.
- The belief was resolved (confirmed or corrected) once the outcome arrived.
- Trends show accurate calibration data from the pre-registration.

Pitfalls:
- Do not enter pre-registered beliefs at certainty 1.0 — that defeats calibration.
- Do not correct the pre-registered belief before the outcome is known.
- Do not skip setting provenance — it is the anchor for finding the belief later.
- Do not forget to defer the belief until the resolution date.

Tips and tricks:
- Pre-registration is most valuable for beliefs with certainty between 0.3 and 0.8 — these generate the most calibration signal.
- Record the decision context in provenance so future review has full context.
- Multiple pre-registered beliefs can be entered for competing hypotheses about the same outcome.

Tool calls to prefer:
- `remember_belief` with honest certainty and provenance
- `revise_belief` with `defer` initially, then `confirm` or `correct` at resolution
- `review_codex` with `trends` for calibration tracking

Related skills:
- `defer-beliefs-pending-outcomes`
- `run-calibration-pass`|js};
  }

let direct_supersession_between_beliefs =
  {
    name = "direct-supersession-between-beliefs";
    description =
      {js|Express that one belief already covers another by forgetting the weaker one with a successor pointer, without creating new entries.|js};
    content =
      {js|# Direct Supersession Between Beliefs

Primary tools:
- `inspect_codex_item`
- `revise_belief`

Goal:
- Remove a redundant belief by pointing it to its better counterpart, preserving the supersession record in lineage.

When to use:
- Two beliefs exist about the same topic and one is clearly more authoritative, recent, or comprehensive.
- You want to express "this belief is covered by that one" without creating a new merged entry.
- After a correction created a new belief, the old one should point to the successor.

When not to use:
- Both beliefs add unique information — use merge instead.
- The two beliefs are about genuinely different topics — use dismiss instead.
- You want to create a new combined belief — use merge or correct.

Step-by-step sequence:
1. Use `inspect_codex_item` on both beliefs to compare their claims, certainty, evidence, and lineage.
2. Identify the stronger belief (higher evidence, certainty, recency, or source quality).
3. Use `revise_belief` with `action: "forget"` on the weaker belief, setting `successorId` to the stronger belief's id.
4. Verify the response confirms the supersession was recorded.
5. Use `inspect_codex_item` on the surviving belief to confirm the lineage shows the supersession.

Validation checks:
- The weaker belief no longer appears in active recall results.
- The stronger belief remains active and unchanged.
- Inspecting the surviving belief shows the supersession in its lineage context.

Pitfalls:
- Do not forget a belief without setting `successorId` when a clear winner exists — that loses the relationship.
- Do not supersede the stronger belief by mistake.
- Do not use supersession when the two beliefs are genuinely independent.

Tips and tricks:
- Supersession is cleaner than merge when one belief strictly dominates the other with no unique information lost.
- The superseded belief's claim remains visible in lineage for audit but exits active recall.
- This is the preferred resolution for proximity pairs where one is strictly better.

Tool calls to prefer:
- `inspect_codex_item` on both beliefs
- `revise_belief` with `action: "forget"` and `successorId`

Related skills:
- `resolve-near-duplicate-beliefs`
- `correct-belief-lineage-honestly`|js};
  }

let dismiss_false_proximity_pairs =
  {
    name = "dismiss-false-proximity-pairs";
    description =
      {js|Suppress proximity pairs that are topically near but genuinely distinct, using exponential backoff to handle recurrence.|js};
    content =
      {js|# Dismiss False Proximity Pairs

Primary tools:
- `inspect_codex_item`
- `dismiss_proximity`

Goal:
- Clean up false positive proximity alerts so they do not clutter the maintenance queue, while allowing them to resurface if one belief changes.

When to use:
- Proximity flagged two beliefs that are about different things despite textual or semantic similarity.
- The pair has already been evaluated and confirmed as genuinely distinct.
- Proximity alerts for the same pair keep recurring in flags.

When not to use:
- The pair might actually be duplicates — use `resolve-near-duplicate-beliefs` instead.
- One belief should supersede the other — use `direct-supersession-between-beliefs`.

Step-by-step sequence:
1. Use `inspect_codex_item` on one of the flagged beliefs to see its proximity matches.
2. Verify that the proximity pair is genuinely unrelated by comparing the claims semantically.
3. Use `dismiss_proximity` with both belief ids to suppress the pair.
4. Note that the dismissal uses exponential backoff — repeated dismissals of the same pair extend the suppression window.
5. If the pair resurfaces after the backoff expires and the beliefs are still genuinely distinct, dismiss again.

Validation checks:
- The dismissed pair no longer appears in the proximity list for either belief.
- The dismissal was recorded (not silently dropped).
- If the pair was dismissed before, the backoff window is longer this time.

Pitfalls:
- Do not dismiss pairs that are genuine duplicates — that hides real overlap.
- Do not dismiss without inspecting both beliefs first.
- Do not expect dismissals to be permanent — they expire on purpose so that changed beliefs get re-evaluated.

Tips and tricks:
- Exponential backoff means frequently dismissed pairs become less noisy over time without permanent suppression.
- Dismissals are cheap — when in doubt between "genuinely distinct" and "might overlap", err on the side of dismissing and letting it resurface later.
- Bulk dismissal after batch ingestion is common; process all proximity flags in one pass.

Tool calls to prefer:
- `inspect_codex_item` for claim comparison
- `dismiss_proximity` for the suppression

Related skills:
- `resolve-near-duplicate-beliefs`
- `review-flags-batch`|js};
  }

let monitor_portfolio_health =
  {
    name = "monitor-portfolio-health";
    description =
      {js|Regular status and trends review as a maintenance ritual to catch problems before they compound.|js};
    content =
      {js|# Monitor Portfolio Health

Primary tools:
- `review_codex`
- `inspect_codex_item`

Goal:
- Perform a lightweight health check on the entire codex, identifying emerging issues before they degrade integrity.

When to use:
- As a periodic ritual (daily, weekly, or after significant changes).
- Before starting a new task that depends on codex accuracy.
- After a batch ingestion or large correction pass.

When not to use:
- You need to find a specific belief — use `search_codex`.
- You are already in the middle of flag processing — continue with that skill.

Step-by-step sequence:
1. Use `review_codex` with `view: "status"` to see integrity, total beliefs, strength distribution, certainty distribution, and evidence distribution.
2. Check integrity: above 0.7 is healthy, 0.5-0.7 needs attention, below 0.5 requires immediate diagnosis.
3. Check strength counts: a high ratio of weak beliefs suggests many unverified entries.
4. Use `review_codex` with `view: "trends"` to see if metrics are improving or declining.
5. Check calibration alerts: rising revised high-certainty counts signal overconfidence.
6. If flags are accumulating, note the backlog size and dominant reason codes.
7. If anything needs attention, switch to the appropriate skill: `diagnose-declining-integrity`, `process-stale-beliefs`, `run-calibration-pass`, or `review-flags-batch`.

Validation checks:
- All three review views were consulted (status, trends, and optionally flags).
- Anomalies were identified and routed to the right remediation skill.
- No silent degradation was ignored.

Pitfalls:
- Do not skip the trends view — status alone is a snapshot, trends show direction.
- Do not act on status alone without understanding why a metric is off.
- Do not treat monitoring as a substitute for active maintenance.

Tips and tricks:
- Log the integrity score after each monitoring pass to track long-term trajectory.
- A stable integrity above 0.7 with a shrinking flag queue means the codex is healthy.
- If integrity is high but trends show rising revisions, calibration may be off.

Tool calls to prefer:
- `review_codex` with `status` and `trends`
- `inspect_codex_item` for spot-checking beliefs that represent anomalies

Related skills:
- `diagnose-declining-integrity`
- `run-calibration-pass`
- `review-flags-batch`|js};
  }

let all =
  [
    search_and_retrieve_beliefs;
    capture_beliefs_well;
    review_flags_batch;
    resolve_near_duplicate_beliefs;
    correct_belief_lineage_honestly;
    handle_ambiguous_belief_updates;
    process_stale_beliefs;
    run_calibration_pass;
    defer_beliefs_pending_outcomes;
    erase_beliefs_for_privacy;
    batch_ingest_with_deduplication;
    diagnose_declining_integrity;
    upgrade_source_evidence;
    pre_register_beliefs_before_decisions;
    direct_supersession_between_beliefs;
    dismiss_false_proximity_pairs;
    monitor_portfolio_health;
  ]

let find name = List.find_opt (fun guide -> guide.name = name) all
