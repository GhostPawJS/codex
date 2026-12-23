(** The eight tools: contract, metadata and handlers. *)

module S = Json_schema

type t = {
  name : string;
  description : string;
  when_to_use : string;
  when_not_to_use : string;
  read_only : bool;
  clarifies : bool;
  target : string;
  input_descriptions : (string * string) list;
  output_description : string;
  schema : S.t;
  example : Json.t;
  run : Db.t -> Json.t -> Tool.t;
}

let side_effects tool = if tool.read_only then "none" else "writes_state"
let plural count = if count = 1 then "" else "s"
let count_of count noun = string_of_int count ^ " " ^ noun ^ plural count
let quoted claim = "\"" ^ claim ^ "\""
let get = Json.get
let int_of input name = Json.to_int (get input name)

(* {1 search_codex} *)

let search_schema =
  S.object_
    [
      ("topic", S.string "Optional non-empty exact topic label.");
      ("fts", S.boolean "Use raw FTS5 syntax; defaults to false.");
      ("prefix", S.string "Case-insensitive claim prefix; query is required.");
      ("query", S.string "Free-form natural language query.");
      ("limit", S.integer "Maximum number of results.");
      ( "minScore",
        S.number
          "Minimum final recall score, default 0.01; relative relevance filtering also applies." );
      ("category", S.enum Kinds.category_names "Optional category filter.");
      ("source", S.enum Kinds.source_names "Optional source filter.");
    ]
    ~required:[ "query" ] "Search active beliefs by query."

let search db input =
  let query = get input "query" in
  let found =
    Tool.guard search_schema input ~summary:"Could not search the codex." (fun () ->
        let query = Json.to_text query in
        let { Recall.hits; common_only } =
          Recall.search db query (Codec.recall_options input) ~now:(Clock.now ())
        in
        let of_hit f (hit : Recall.hit) = f hit.belief in
        match hits with
        | [] ->
            Tool.success "No matching beliefs." (Results [])
              ~next:
                [
                  Tool.review_next "flags"
                    {js|No recall results — try reviewing flags for beliefs needing attention.|js};
                ]
              ~warnings:
                [ { warning = "no_match"; text = "No belief matches the query terms." } ]
        | _ ->
            Tool.success
              ("Found " ^ count_of (List.length hits) "belief" ^ ".")
              (Results hits)
              ~entities:(List.map (of_hit Tool.belief_ref) (Slice.take 5 hits))
              ~next:
                (List.map
                   (of_hit (fun (b : Belief.t) -> Tool.inspect_next ~claim:b.claim b.id))
                   (Slice.take 3 hits))
              ~warnings:
                (if common_only then
                   [
                     {
                       warning = "partial_match";
                       text = "Only common terms matched; showing at most three beliefs.";
                     };
                   ]
                 else []))
  in
  match found.body with
  | Failure f when f.code = "invalid_input" && Text.starts_with f.message "Invalid FTS query " ->
      let message =
        "Invalid FTS query " ^ Json.print query ^ " (omit --fts to search literal text)"
      in
      { found with body = Failure { f with message; recovery = None } }
  | _ -> found

let search_codex =
  {
    name = "search_codex";
    description =
      "Search active beliefs by natural language query. Returns ranked matches with recall scores \
       and transparency metadata.";
    when_to_use =
      "Use this to find beliefs about a topic before acting on them. Always search before creating \
       a new belief to avoid duplicates.";
    when_not_to_use =
      {js|Do not use this for browsing all beliefs — use review_codex with the status or flags view instead.|js};
    read_only = true;
    clarifies = false;
    target = "belief";
    input_descriptions =
      [
        ("fts", "Use raw FTS5 syntax; defaults to false.");
        ( "prefix",
          "Case-insensitive claim prefix after trimming leading whitespace. Query is required." );
        ("query", "Free-form natural language query describing what to recall.");
        ("limit", "Maximum number of results. Defaults to 20.");
        ( "minScore",
          "Minimum final recall score threshold. Defaults to 0.01; relative relevance filtering \
           also applies." );
        ("category", "Optional filter: preference, fact, procedure, capability, or custom.");
        ("source", "Optional filter: explicit, observed, distilled, or inferred.");
      ];
    output_description =
      "Ranked active belief matches with recall scores, score parts breakdown, certainty, \
       freshness, and strength tier.";
    schema = search_schema;
    example = Json.record [ ("query", Json.text "deployment schedule") ];
    run = search;
  }

(* {1 review_codex} *)

let review_schema =
  S.object_
    [
      ("topic", S.string "Exact topic filter for list.");
      ( "view",
        S.enum
          [ "flags"; "status"; "log"; "trends"; "duplicates"; "list" ]
          "Which codex review surface to load. Flags suppress single_evidence, low_trust and gap \
           for beliefs created less than seven days ago." );
      ("limit", S.integer "Maximum entries for log or duplicates.");
      ( "crossEntity",
        S.boolean "Include duplicate candidates across different claim prefixes. Defaults to false."
      );
      ("byPrefix", S.boolean "Include active claim prefix counts in status.");
      ("now", S.integer "Optional timestamp override for freshness computation.");
    ]
    ~required:[ "view" ] "Load a codex review surface."

let review_flags db ~now =
  let flags = Review.flags db ~now in
  let count = List.length flags in
  let next (f : Review.flagged) =
    let { Belief.id; claim; _ } = f.belief in
    [
      Tool.inspect_next ~claim id;
      Tool.revise_next "confirm" id ("Confirm " ^ quoted claim ^ " if it still holds.");
    ]
  in
  Tool.success
    (count_of count "belief" ^ " flagged for review.")
    (View (Flags flags))
    ~entities:
      (List.map (fun (f : Review.flagged) -> Tool.belief_ref f.belief) (Slice.take 5 flags))
    ~next:(Slice.concat_map next (Slice.take 3 flags))
    ~warnings:
      (if count = 0 then
         [ { warning = "empty_result"; text = "No beliefs need attention right now." } ]
       else [])

let review_log db ~limit =
  let entries = Review.log db ~limit in
  Tool.success
    (string_of_int (List.length entries) ^ " recent log entries.")
    (View (Log entries))
    ~entities:
      (List.map (fun (e : Review.entry) -> Tool.entity ~claim:e.claim e.id) (Slice.take 5 entries))

let review_status db ~by_prefix ~now =
  let status = Review.status db ~by_prefix ~now in
  Tool.success
    ("Codex integrity: "
    ^ Num.to_string (Num.round status.integrity)
    ^ "%. " ^ string_of_int status.active ^ " active beliefs held.")
    (View (Status status))

let review_trends db =
  let trends = Review.trends db in
  let alerts = List.length trends.alerts and growing = string_of_int (List.length trends.growing) in
  Tool.success
    (if alerts > 0 then
       count_of alerts "calibration alert" ^ ". " ^ growing ^ " growing categories."
     else growing ^ " growing categories tracked.")
    (View (Trends trends))

let review db input =
  Tool.guard review_schema input ~summary:"Could not load the codex review surface." (fun () ->
      let now = Option.value (Codec.number_field input "now") ~default:(Clock.now ()) in
      let limit = Option.value (Codec.number_field input "limit") ~default:Review.default_limit in
      match Json.to_text (get input "view") with
      | "flags" -> review_flags db ~now
      | "log" -> review_log db ~limit
      | "status" -> review_status db ~by_prefix:(Codec.flag_field input "byPrefix") ~now
      | "trends" -> review_trends db
      | "duplicates" ->
          let cross_entity = Codec.flag_field input "crossEntity" in
          let pairs = Review.duplicates db ~cross_entity ~limit:(Slice.whole limit) ~now in
          Tool.success
            (string_of_int (List.length pairs) ^ " near-duplicate pairs.")
            (View (Duplicates pairs))
      | _ ->
          let beliefs = Review.list db ~topic:(Codec.text_field input "topic") ~limit ~now in
          Tool.success
            (string_of_int (List.length beliefs) ^ " active beliefs.")
            (View (List beliefs)))

let review_codex =
  {
    name = "review_codex";
    description =
      "Load a codex review surface: flags for beliefs needing attention, status for portfolio \
       health, log for recent activity, trends for time-based patterns, or duplicates for nearby \
       active pairs sharing a claim prefix (unprefixed claims pair together).";
    when_to_use =
      "Use this when you need an overview of the codex state rather than a specific belief. Start \
       with flags for maintenance, status for a dashboard, or log for recent changes.";
    when_not_to_use =
      {js|Do not use this to find a specific belief by topic — use search_codex instead. Do not use this to inspect one belief deeply — use inspect_codex_item.|js};
    read_only = true;
    clarifies = false;
    target = "belief";
    input_descriptions =
      [
        ("view", "Which review surface: flags, status, log, trends, or duplicates.");
        ("limit", "Maximum entries for log or duplicates. Defaults to 20.");
        ( "crossEntity",
          "Include duplicate candidates across different claim prefixes. Defaults to false." );
        ("byPrefix", "Include active claim prefix counts in status.");
        ("now", "Optional timestamp override for freshness computation in flags and status.");
      ];
    output_description =
      "One review surface payload. Flags include reason codes and review priority. Status includes \
       integrity, distributions, and averages. Log includes typed entries. Trends include growing \
       categories and calibration alerts.";
    schema = review_schema;
    example = Json.record [ ("view", Json.text "flags") ];
    run = review;
  }

(* {1 inspect_codex_item} *)

let inspect_schema =
  S.object_
    [ ("beliefId", S.integer "Belief identifier.") ]
    ~required:[ "beliefId" ] "Inspect one belief in detail."

let inspect db input =
  Tool.guard inspect_schema input ~summary:"Could not inspect the belief." (fun () ->
      let id = int_of input "beliefId" in
      match Review.detail db id ~now:(Clock.now ()) with
      | None ->
          Tool.failure ~kind:"domain" ~code:"not_found" "Belief not found."
            ("Belief " ^ Json.display (get input "beliefId") ^ " does not exist.")
            ~recovery:
              "Search by query to locate a current belief id; for example query=\"deployment \
               schedule\"."
      | Some (detail, lineage) ->
          let belief = detail.belief in
          let claim = quoted belief.claim in
          let active = Belief.is_active belief in
          let others = List.filter (fun (b : Belief.t) -> b.id <> belief.id) lineage in
          Tool.success
            (if active then
               "Belief " ^ claim ^ {js| — certainty |js}
               ^ Num.to_string belief.certainty
               ^ ", "
               ^ Kinds.strength_name (Belief.strength belief)
               ^ " strength, "
               ^ string_of_int (List.length detail.proximity)
               ^ " nearby."
             else "Belief " ^ claim ^ " is superseded.")
            (Inspected (detail, lineage))
            ~entities:(List.map Tool.belief_ref (belief :: Slice.take 2 others))
            ~next:
              ((if active then
                  [
                    Tool.revise_next "confirm" id ("Confirm " ^ claim ^ " if it still holds.");
                    Tool.revise_next "correct" id
                      ("Correct " ^ claim ^ " if the understanding has changed.");
                  ]
                else [])
              @ Tool.proximity_next id detail.proximity 2))

let inspect_codex_item =
  {
    name = "inspect_codex_item";
    description =
      "Inspect one belief in full detail: certainty, freshness, display strength (strong if \
       certainty >= 0.7 or certainty >= 0.4 and freshness >= 0.7), integrityTier (strong if \
       certainty >= 0.7), source, category, lineage chain, proximity to similar beliefs, and \
       version diff when applicable.";
    when_to_use =
      "Use this after finding a belief through search_codex or review_codex to understand it \
       deeply before deciding whether to confirm, correct, or forget it.";
    when_not_to_use =
      {js|Do not use this for bulk browsing — use review_codex for lists. Do not call this without a specific belief id.|js};
    read_only = true;
    clarifies = false;
    target = "belief";
    input_descriptions = [ ("beliefId", "The numeric id of the belief to inspect.") ];
    output_description =
      "Full belief detail record with derived state, lineage chain with all predecessors and \
       successors, proximity matches with similarity scores, and version diff for revisions.";
    schema = inspect_schema;
    example = Json.record [ ("beliefId", Json.int 1) ];
    run = inspect;
  }

(* {1 remember_belief} *)

let remember_schema =
  S.object_
    [
      ("topic", S.string "Optional non-empty exact topic label.");
      ("claim", S.string "The proposition being asserted.");
      ("source", S.enum Kinds.source_names "Where the belief came from.");
      ("category", S.enum Kinds.category_names "What kind of claim.");
      ("certainty", S.number {js|Optional initial certainty 0–1.|js});
      ("provenance", S.string "Optional origin reference.");
      ("allowDuplicate", S.boolean "Create a separate belief even if the normalized claim exists.");
    ]
    ~required:[ "claim"; "source"; "category" ]
    "Create a new belief."

let remember db input =
  Tool.guard remember_schema input ~summary:"Could not capture the belief." (fun () ->
      let result =
        Remember.run db (Codec.remember_input input) ~proximity:true ~now:(Clock.now ())
      in
      let { Belief.id; claim; _ } = result.belief in
      let entities = [ Tool.belief_ref result.belief ] in
      if result.duplicate then
        Tool.make
          ("Belief already exists: " ^ string_of_int id ^ ".")
          (No_op (Remembered (result, None)))
          ~entities
          ~warnings:
            [
              {
                warning = "duplicate";
                text = "An active belief has the same normalized claim.";
              };
            ]
      else
        let nearby = count_of (List.length result.proximity) "nearby belief" in
        let nearest =
          match result.proximity with
          | [] -> None
          | { belief; similarity } :: _ ->
              Some { Tool.id = belief.id; claim = belief.claim; similarity }
        in
        let captured = "Captured belief " ^ quoted claim ^ "." in
        Tool.success
          (if nearest = None then captured
           else captured ^ " " ^ nearby ^ {js| found — check for duplicates.|js})
          (Remembered (result, nearest))
          ~entities
          ~next:
            ((Tool.inspect_next ~claim id :: Tool.proximity_next id result.proximity 3)
            @ [ Tool.search_next claim "Search for related beliefs to check for overlap." ])
          ~warnings:
            (if nearest = None then []
             else
               [
                 {
                   warning = "partial_match";
                   text = nearby ^ {js| detected — review for possible duplicates.|js};
                 };
               ]))

let remember_belief =
  {
    name = "remember_belief";
    description =
      "Capture a belief from a claim, source, and category. Reuses active normalized duplicates \
       unless allowDuplicate is set, and detects nearby beliefs.";
    when_to_use =
      {js|Use this when a new proposition should enter the codex. Always search first to check whether the belief already exists — prefer confirming or correcting an existing belief over creating a duplicate.|js};
    when_not_to_use =
      "Do not use this to update an existing belief. Use revise_belief with the correct, confirm, \
       or merge action instead.";
    read_only = false;
    clarifies = false;
    target = "belief";
    input_descriptions =
      [
        ( "claim",
          {js|The proposition being asserted. One claim per belief — split compound statements. When storing beliefs about a person whose name is known, use their actual name as the claim subject rather than generic labels like "User" or "The user" so that name-based recall works in future sessions.|js}
        );
        ( "source",
          "Where the belief came from: explicit (stated), observed (behavior), distilled \
           (extracted), or inferred (concluded)." );
        ("category", "What kind of claim: preference, fact, procedure, capability, or custom.");
        ("certainty", {js|Optional initial certainty 0–1. Defaults to source-weighted value.|js});
        ( "provenance",
          "Optional origin reference (session id, URL, context), appended even on duplicate adds."
        );
      ];
    output_description =
      "The created or reused belief record with derived state, plus proximity matches showing \
       nearby existing beliefs that may overlap.";
    schema = remember_schema;
    example =
      Json.record
        [
          ("claim", Json.text "Deploys go out on Tuesdays.");
          ("source", Json.text "explicit");
          ("category", Json.text "procedure");
        ];
    run = remember;
  }

(* {1 revise_belief} *)

let revise_schema =
  S.object_
    [
      ("topic", S.string "Optional non-empty exact topic label.");
      ("action", S.enum [ "confirm"; "correct"; "merge"; "forget"; "defer" ] "Revision action.");
      ("beliefId", S.integer "Single belief id.");
      ("beliefIds", S.array (S.integer "Belief id.") "Belief ids for merge.");
      ("claim", S.string "Replacement or merged claim.");
      ("successorId", S.integer "Existing active successor belief id.");
      ( "deferredUntil",
        S.integer
          "Deferred review date: tomorrow, +3d, YYYY-MM-DD, DD.MM.YYYY, ISO with zone, or epoch \
           ms. Calendar dates use the process time zone." );
      ("source", S.enum Kinds.source_names "Optional replacement source.");
      ("category", S.enum Kinds.category_names "Optional replacement category.");
      ("certainty", S.number "Optional certainty override.");
      ( "provenance",
        S.string
          "Optional origin reference appended to provenanceSources; the legacy provenance view is \
           preserved when omitted." );
    ]
    ~required:[ "action" ] "Revise an existing belief."

let inspect_belief (belief : Belief.t) = [ Tool.inspect_next ~claim:belief.claim belief.id ]

let confirm db ~id ~provenance ~now =
  match id with
  | None -> Tool.clarify "Which belief should be confirmed?" [ "beliefId" ]
  | Some id ->
      let belief = Revise.confirm db id ~provenance ~now in
      Tool.success
        ("Confirmed " ^ quoted belief.claim ^ {js| — certainty now |js}
        ^ Num.fixed2 belief.certainty ^ ", evidence "
        ^ string_of_int belief.evidence
        ^ ".")
        (Revised belief)
        ~entities:[ Tool.belief_ref belief ]
        ~next:(inspect_belief belief)

let missing names = List.filter_map (fun (absent, name) -> if absent then Some name else None) names

let correct db input ~id ~has_claim ~now =
  match id with
  | Some id when has_claim -> (
      let result = Revise.correct db id (Codec.correction input) ~proximity:true ~now in
      let belief = result.belief in
      match belief.id = id with
      | true ->
          Tool.make
            ("Belief " ^ string_of_int id ^ " already has the same normalized claim.")
            (No_op (Unchanged result))
            ~entities:[ Tool.belief_ref belief ]
      | false ->
          let nearby = List.length result.proximity in
          Tool.success
            ("Corrected belief " ^ string_of_int id ^ {js| → |js} ^ string_of_int belief.id ^ " "
            ^ quoted belief.claim ^ "."
            ^ if nearby > 0 then " " ^ string_of_int nearby ^ " nearby." else "")
            (Corrected result)
            ~entities:[ Tool.belief_ref belief; Tool.entity id ]
            ~next:(inspect_belief belief @ Tool.proximity_next belief.id result.proximity 2))
  | _ ->
      Tool.clarify "Correction requires the old belief id and the replacement claim."
        (missing [ (id = None, "beliefId"); (not has_claim, "claim") ])

let merge db input ~has_claim ~now =
  let merge = Codec.merge input in
  match (merge.ids, merge.successor) with
  | [], _ | [ _ ], None -> Tool.clarify "Merge requires at least two belief ids." [ "beliefIds" ]
  | ids, successor ->
      if (not has_claim) && successor = None then
        Fault.raise_ Validation "Merge requires --claim.";
      let belief = Revise.merge db merge ~now in
      Tool.success
        ("Merged " ^ string_of_int (List.length ids) ^ " beliefs into " ^ quoted belief.claim ^ ".")
        (Merged (belief, ids))
        ~entities:[ Tool.belief_ref belief ]
        ~next:(inspect_belief belief)

let forget db input ~id ~provenance ~now =
  match id with
  | None -> Tool.clarify "Which belief should be forgotten?" [ "beliefId" ]
  | Some id ->
      let successor = Codec.int_field input "successorId" in
      let belief = Revise.forget db id ~successor ~provenance ~now in
      Tool.success
        ("Forgot belief " ^ string_of_int id
        ^ (match successor with
          | Some next when next <> 0 -> ", superseded to " ^ string_of_int next
          | _ -> "")
        ^ ".")
        (Revised belief)
        ~entities:[ Tool.belief_ref belief ]
        ~next:[ Tool.review_next "flags" "Continue reviewing flagged beliefs." ]

let defer db input ~id ~provenance ~now =
  let until = Codec.number_field input "deferredUntil" in
  match (id, until) with
  | Some id, Some until ->
      let belief = Revise.defer db id ~until ~provenance ~now in
      Tool.success
        ("Deferred belief " ^ quoted belief.claim ^ " until " ^ Num.to_string until ^ ".")
        (Revised belief)
        ~entities:[ Tool.belief_ref belief ]
        ~next:[ Tool.review_next "flags" "Continue reviewing other flagged beliefs." ]
  | _ ->
      Tool.clarify "Defer requires the belief id and a deferredUntil timestamp."
        (missing [ (id = None, "beliefId"); (until = None, "deferredUntil") ])

let revise db input =
  let action = Json.display (get input "action") in
  Tool.guard revise_schema input
    ~summary:("Could not " ^ action ^ " the belief.")
    (fun () ->
      let now = Clock.now () in
      let id = Codec.int_field input "beliefId" in
      let provenance = Codec.text_field input "provenance" in
      let has_claim = not (Json.is_undefined (get input "claim")) in
      match action with
      | "confirm" -> confirm db ~id ~provenance ~now
      | "correct" -> correct db input ~id ~has_claim ~now
      | "merge" -> merge db input ~has_claim ~now
      | "forget" -> forget db input ~id ~provenance ~now
      | _ -> defer db input ~id ~provenance ~now)

let revise_belief =
  {
    name = "revise_belief";
    description =
      "Revise an existing belief: confirm it still holds, correct it with a new claim, merge \
       multiple beliefs into one, forget it from active recall, or defer its next flag review.";
    when_to_use =
      "Use this after inspecting a belief to act on it. Choose the action that matches the \
       situation: confirm for reinforcement, correct for changed understanding, merge for \
       consolidation, forget for removal from active recall, defer for postponing review.";
    when_not_to_use =
      {js|Do not use this to create a new belief — use remember_belief. Do not use this to permanently delete a belief — use retire_belief.|js};
    read_only = false;
    clarifies = true;
    target = "belief";
    input_descriptions =
      [
        ("action", "The revision verb: confirm, correct, merge, forget, or defer.");
        ("beliefId", "The belief to revise. Required for confirm, correct, forget, defer.");
        ("beliefIds", "Two or more belief ids to merge. Required for merge.");
        ( "claim",
          "Replacement claim text. Required for correct and for merge without an existing \
           successor." );
        ("successorId", "Existing active belief to supersede to. Optional for merge and forget.");
        ( "deferredUntil",
          "Timestamp until which the belief is excluded from flags. Required for defer." );
        ("source", "Optional replacement source for correct and merge.");
        ("category", "Optional replacement category for correct and merge.");
        ("certainty", "Optional certainty override for correct and merge.");
      ];
    output_description =
      "The updated belief record. Correct also returns the superseded id and proximity matches. \
       Merge returns the merged ids.";
    schema = revise_schema;
    example = Json.record [ ("action", Json.text "confirm"); ("beliefId", Json.int 1) ];
    run = revise;
  }

(* {1 retire_belief} *)

let retire_schema =
  S.object_
    [ ("beliefId", S.integer "Belief id to delete.") ]
    ~required:[ "beliefId" ] "Permanently delete a belief and its lineage."

let retire db input =
  Tool.guard retire_schema input ~summary:"Could not delete the belief." (fun () ->
      match Revise.erase db (int_of input "beliefId") with
      | [] ->
          Tool.success {js|Nothing to delete — belief does not exist.|js} (Retired [])
            ~warnings:
              [
                {
                  warning = "empty_result";
                  text = "Belief " ^ Json.display (get input "beliefId") ^ " was not found.";
                };
              ]
      | ids ->
          Tool.success
            ("Permanently deleted " ^ count_of (List.length ids) "belief" ^ " from lineage.")
            (Retired ids)
            ~next:[ Tool.review_next "status" "Check codex status after deletion." ])

let retire_belief =
  {
    name = "retire_belief";
    description =
      "WARNING: Hard-deletes the whole lineage (the belief and all its predecessors/successors) \
       and cannot be undone. Use belief forget for soft removal that keeps lineage.";
    when_to_use =
      "Use this only for privacy cleanup or hard erasure. The belief and all of its lineage \
       (predecessors and successors) will be destroyed.";
    when_not_to_use =
      {js|Do not use this for normal belief lifecycle — use revise_belief with the forget action to preserve the audit trail.|js};
    read_only = false;
    clarifies = false;
    target = "belief";
    input_descriptions =
      [ ("beliefId", "The belief to delete. Its entire lineage chain will be removed.") ];
    output_description =
      "The list of belief ids that were deleted, including all predecessors and successors in the \
       lineage.";
    schema = retire_schema;
    example = Json.record [ ("beliefId", Json.int 1) ];
    run = retire;
  }

(* {1 dismiss_proximity} *)

let dismiss_schema =
  S.object_
    [ ("beliefA", S.integer "First belief id."); ("beliefB", S.integer "Second belief id.") ]
    ~required:[ "beliefA"; "beliefB" ]
    "Dismiss a misleading proximity pair."

let dismiss db input =
  Tool.guard dismiss_schema input ~summary:"Could not dismiss the proximity pair." (fun () ->
      let d =
        Dismissal.record db (int_of input "beliefA") (int_of input "beliefB") ~now:(Clock.now ())
      in
      Tool.success
        ("Dismissed proximity between beliefs " ^ Num.show d.belief_a ^ " and "
       ^ Num.show d.belief_b ^ " (count: " ^ string_of_int d.count ^ ").")
        (Dismissed d)
        ~entities:[ Tool.dismissal_ref d ]
        ~next:[ Tool.review_next "flags" "Continue processing flagged beliefs." ])

let dismiss_proximity =
  {
    name = "dismiss_proximity";
    description =
      {js|Record that two beliefs are not meaningfully related despite proximity detection. Uses exponential backoff — the pair will resurface less frequently with each dismissal.|js};
    when_to_use =
      "Use this after inspecting two proximate beliefs and determining they are not duplicates or \
       in conflict. The dismissal suppresses the pair in future proximity results.";
    when_not_to_use =
      {js|Do not use this if the beliefs are genuinely related — instead use revise_belief to merge, correct, or forget one of them.|js};
    read_only = false;
    clarifies = false;
    target = "dismissal";
    input_descriptions =
      [
        ("beliefA", "First belief id in the pair.");
        ( "beliefB",
          {js|Second belief id in the pair. Order does not matter — the pair is canonicalized.|js} );
      ];
    output_description =
      "The dismissal record with current dismiss count and resurface-after timestamp showing when \
       the pair will reappear in proximity results.";
    schema = dismiss_schema;
    example = Json.record [ ("beliefA", Json.int 1); ("beliefB", Json.int 2) ];
    run = dismiss;
  }

(* {1 import_beliefs} *)

let import_schema =
  S.object_
    [
      ("items", S.array S.any "Belief objects; each item is validated inside the batch.");
      ( "input",
        S.string
          ("JSON array or JSON Lines text; CLI accepts @file or @- stdin. Valid sources: "
          ^ Text.concat ", " Kinds.source_names
          ^ ".") );
      ("dryRun", S.boolean "Validate and roll back; ids are provisional.");
    ]
    ~required:[] "Atomic belief import."

let import db input =
  Tool.guard import_schema input ~summary:"Could not import beliefs." (fun () ->
      let items = get input "items" and text = get input "input" in
      if Json.is_undefined items = Json.is_undefined text then
        Fault.raise_ Validation "Provide exactly one of items or input (JSON array / JSON Lines).";
      let inputs =
        if Json.is_undefined items then Import.parse (Json.to_text text) else Json.items items
      in
      let result =
        Import.run db inputs ~decode:Codec.import_item
          ~dry_run:(Codec.flag_field input "dryRun")
          ~now:(Clock.now ())
      in
      if List.exists Import.failed result.items then
        let problems =
          List.filter_map
            (fun (item : Import.item) ->
              match item.error with
              | Some error when error <> Import.rolled_back ->
                  Some ("Item " ^ string_of_int item.index ^ ": " ^ error)
              | _ -> None)
            result.items
        in
        Tool.failure ~kind:"domain" ~code:"invalid_input" "Belief import rolled back."
          ("No items were persisted. " ^ Text.concat " " problems)
          ~details:(Codec.import result)
          ~recovery:"Correct the indexed item errors and retry the whole batch."
      else
        let count = string_of_int (List.length result.items) in
        Tool.success
          (if result.dry_run then
             "Validated " ^ count ^ " beliefs (dry run; no writes persisted)."
           else "Imported " ^ count ^ " beliefs.")
          (Imported result)
          ~entities:
            (if result.dry_run then []
             else
               List.map2
                 (fun (item : Import.item) raw ->
                   Tool.entity
                     ~claim:(Json.to_text (get raw "claim"))
                     (Option.value item.id ~default:0))
                 result.items inputs))

let import_beliefs =
  {
    name = "import_beliefs";
    description =
      "Import a JSON array or JSON Lines of beliefs atomically; report indexed ids or errors. Dry \
       runs roll back and return provisional ids.";
    when_to_use = "Use for batch capture of existing beliefs.";
    when_not_to_use = "Use remember_belief for one belief and revise_belief for revisions.";
    read_only = false;
    clarifies = false;
    target = "belief";
    input_descriptions =
      [
        ( "items",
          "Belief objects with claim, source, category and optional certainty, provenance, topic, \
           allowDuplicate." );
        ("input", "JSON array or JSON Lines text, alternative to items.");
        ("dryRun", "Validate using the write path and roll back.");
      ];
    output_description =
      "Indexed ids on success (provisional for dry run). On failure error.details.items reports \
       per-item errors; all writes roll back.";
    schema = import_schema;
    example =
      Json.record
        [
          ( "items",
            Json.list Fun.id
              [
                Json.record
                  [
                    ("claim", Json.text "Deploys go out on Tuesdays.");
                    ("source", Json.text "explicit");
                    ("category", Json.text "procedure");
                    ("topic", Json.text "deploy");
                  ];
              ] );
        ];
    run = import;
  }

let all =
  [
    search_codex;
    review_codex;
    inspect_codex_item;
    remember_belief;
    revise_belief;
    retire_belief;
    dismiss_proximity;
    import_beliefs;
  ]

(** Metadata printed by [tools --json] and [describe --json]. *)
let to_json tool =
  Json.record
    [
      ("name", Json.text tool.name);
      ("description", Json.text tool.description);
      ("whenToUse", Json.text tool.when_to_use);
      ("whenNotToUse", Json.text tool.when_not_to_use);
      ("readOnly", Json.boolean tool.read_only);
      ("sideEffects", Json.text (side_effects tool));
      ("inputSchema", tool.schema.json);
      ("example", tool.example);
    ]
