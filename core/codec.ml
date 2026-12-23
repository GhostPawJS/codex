(** The single JSON shape of every record, shared by the CLI, the MCP server and the npm package.
    Field order is part of the published contract. *)

let int n = Json.int n
let num x = Json.number x
let text s = Json.text s
let bool b = Json.boolean b
let nullable encode = function Some value -> encode value | None -> Json.null
let optional name encode = function Some value -> [ (name, encode value) ] | None -> []

let belief_fields (b : Belief.t) =
  (("id", int b.id) :: optional "topic" text b.topic)
  @ [
      ("claim", text b.claim);
      ("claimNormalized", text b.normalized);
      ("certainty", num b.certainty);
      ("evidence", int b.evidence);
      ("source", text (Kinds.source_name b.source));
      ("category", text (Kinds.category_name b.category));
      ("createdAt", num b.created_at);
      ("verifiedAt", num b.verified_at);
      ("supersededBy", nullable int b.superseded_by);
      ("provenance", nullable text b.provenance);
      ("provenanceSources", Json.list text b.origins);
      ("deferredUntil", nullable num b.deferred_until);
      ("freshness", num b.freshness);
      ("strength", text (Kinds.strength_name (Belief.strength b)));
      ("integrityTier", text (Kinds.strength_name (Belief.integrity_tier b)));
      ("isActive", bool (Belief.is_active b));
      ("lastChangedAt", num (Belief.last_changed_at b));
    ]

let belief b = Json.record (belief_fields b)
let beliefs = Json.list belief

let near (n : Proximity.near) =
  Json.record (belief_fields n.belief @ [ ("similarity", num n.similarity) ])

let nearby = Json.list near

let hit (h : Recall.hit) =
  let lexical = nullable int h.lexical_rank in
  Json.record
    (belief_fields h.belief
    @ [
        ("recallScore", num h.score);
        ( "scoreParts",
          Json.record
            [
              ("lexicalRank", lexical);
              ("semanticRank", int h.semantic_rank);
              ("lexicalRrf", num h.lexical_rrf);
              ("semanticRrf", num h.semantic_rrf);
              ("semanticSimilarity", num h.similarity);
              ("recallWeight", num h.weight);
              ("finalScore", num h.score);
            ] );
      ])

let hits = Json.list hit

let remembered (r : Remember.result) =
  Json.record
    (belief_fields r.belief
    @ (("proximity", nearby r.proximity) :: (if r.duplicate then [ ("duplicate", bool true) ] else [])))

let corrected (r : Revise.corrected) =
  Json.record
    (belief_fields r.belief
    @ [ ("supersededId", int r.superseded_id); ("proximity", nearby r.proximity) ])

let detail (d : Review.detail) =
  Json.record
    (belief_fields d.belief
    @ [
        ("activeSuccessorId", nullable int d.successor);
        ("lineageDepth", int d.depth);
        ("proximity", nearby d.proximity);
        ( "versionDiff",
          nullable
            (fun before -> Json.record [ ("before", text before); ("after", text d.belief.claim) ])
            d.previous_claim );
      ])

let flagged (f : Review.flagged) =
  Json.record
    (belief_fields f.belief
    @ [
        ("reasonCodes", Json.list (fun flag -> text (Kinds.flag_name flag)) f.reasons);
        ("reviewPriority", num f.priority);
        ("lineageDepth", int f.depth);
      ])

let flags = Json.list flagged

let entry (e : Review.entry) =
  Json.record [ ("id", int e.id); ("type", text e.kind); ("at", num e.at); ("claim", text e.claim) ]

let log = Json.list entry

let status (s : Review.status) =
  let counts name keys = Json.record (List.map (fun (key, count) -> (name key, int count)) keys) in
  Json.record
    ([
       ("activeBeliefCount", int s.active);
       ("denominator", int s.active);
       ("newUnconfirmed", int s.unconfirmed);
       ("totalBeliefCount", int s.total);
       ("integrity", num s.integrity);
       ("strengthCounts", counts Kinds.strength_name s.strengths);
       ("sourceCounts", counts Kinds.source_name s.by_source);
       ("categoryCounts", counts Kinds.category_name s.by_category);
       ("certaintyDistribution", counts Fun.id s.certainty_bands);
       ("evidenceDistribution", counts Fun.id s.evidence_bands);
       ("averageCertainty", num s.average_certainty);
       ("averageFreshness", num s.average_freshness);
     ]
    @ optional "prefixCounts"
        (Json.list (fun (prefix, count) ->
             Json.record [ ("prefix", text prefix); ("count", int count) ]))
        s.prefixes)

let trends (t : Review.trends) =
  Json.record
    [
      ( "growingCategories",
        Json.list
          (fun (category, count) ->
            Json.record [ ("category", text category); ("count", int count) ])
          t.growing );
      ("calibrationAlerts", Json.list text t.alerts);
      ("revisedHighCertaintyCount", int t.revised_high_certainty);
      ("repeatedlyRevisedCount", int t.repeatedly_revised);
    ]

let pairs =
  Json.list (fun (p : Review.pair) ->
      Json.record
        [
          ("beliefA", int p.a);
          ("beliefB", int p.b);
          ("claimA", text p.claim_a);
          ("claimB", text p.claim_b);
          ("similarity", num p.similarity);
        ])

let dismissal (d : Dismissal.t) =
  Json.record
    [
      ("beliefA", int d.belief_a);
      ("beliefB", int d.belief_b);
      ("dismissCount", int d.count);
      ("resurfaceAfter", num d.resurface_after);
    ]

let alias (a : Aliases.t) =
  Json.record [ ("term", text a.term); ("alias", text a.alias); ("createdAt", num a.created_at) ]

let import_fields (r : Import.result) =
  [
    ("committed", bool r.committed);
    ("dryRun", bool r.dry_run);
    ( "items",
      Json.list
        (fun (item : Import.item) ->
          Json.record
            ((("index", int item.index) :: optional "id" int item.id)
            @ (if item.duplicate then [ ("duplicate", bool true) ] else [])
            @ optional "error" text item.error))
        r.items );
  ]

let import r = Json.record (import_fields r)

(* {1 Inputs} *)

(** [None] for absent, undefined and null fields. *)
let field json name decode =
  let value = Json.get json name in
  if Json.is_nullish value then None else Some (decode value)

let text_field json name = field json name Json.to_text
let int_field json name = field json name Json.to_int

(** Unlike elsewhere, null is a mistake here: silently ending a belief would hide it. *)
let successor_field json =
  let id = Json.get json "successorId" in
  if Json.is_undefined id then None else Some (Json.to_int id)

let number_field json name = field json name Json.to_number
let flag_field json name = Json.is_true (Json.get json name)

let topic_field json =
  let topic = Json.get json "topic" in
  if Json.is_undefined topic then None
  else if Json.is_text topic && not (Text.is_blank (Json.to_text topic)) then
    Some (Json.to_text topic)
  else Fault.raise_ Validation "Topic must be a non-empty string."

(* Anything that is not a number fails the range check like NaN does. *)
let certainty_field json =
  field json "certainty" (fun value -> if Json.is_number value then Json.to_number value else Num.nan)

(* Checks run in the documented order, so the first problem reported is stable. *)
let source value = Validate.source ~is_text:(Json.is_text value) (Json.display value)
let category value = Validate.category ~is_text:(Json.is_text value) (Json.display value)

let remember_input json : Remember.input =
  let topic = topic_field json in
  let claim = Json.to_text (Json.get json "claim") in
  Validate.claim claim;
  let source = source (Json.get json "source") in
  let category = category (Json.get json "category") in
  {
    claim;
    source;
    category;
    certainty = certainty_field json;
    provenance = text_field json "provenance";
    topic;
    allow_duplicate = Json.is_truthy (Json.get json "allowDuplicate");
  }

let import_item json =
  let absent name = Json.is_undefined (Json.get json name) in
  if not (Json.is_container json && Json.is_text (Json.get json "claim")) then
    Fault.raise_ Validation "Each item must be a belief object with claim, source and category."
  else if not (absent "allowDuplicate" || Json.is_boolean (Json.get json "allowDuplicate")) then
    Fault.raise_ Validation "allowDuplicate must be a boolean."
  else
    let provenance = Json.get json "provenance" in
    if not (Json.is_nullish provenance || Json.is_text provenance) then
      Fault.raise_ Validation "provenance must be a string."
    else remember_input json

let source_field json = field json "source" source
let category_field json = field json "category" category

let correction json : Revise.correction =
  let topic = topic_field json in
  {
    claim = Json.to_text (Json.get json "claim");
    source = source_field json;
    category = category_field json;
    certainty = certainty_field json;
    provenance = text_field json "provenance";
    topic;
  }

let merge json : Revise.merge =
  let topic = topic_field json and successor = successor_field json in
  {
    ids = List.map Json.to_int (Json.items (Json.get json "beliefIds"));
    claim = text_field json "claim";
    source = source_field json;
    (* A belief that exists keeps its category. *)
    category = (if successor = None then category_field json else None);
    certainty = certainty_field json;
    provenance = text_field json "provenance";
    topic;
    successor;
  }

let recall_options json : Recall.options =
  let d = Recall.defaults in
  (* An empty category or source means "no filter". *)
  let filter name decode =
    match text_field json name with None | Some "" -> None | Some value -> Some (decode value)
  in
  {
    (* Null, which only a library caller can give, asks for beliefs without a topic. *)
    topic =
      (let topic = Json.get json "topic" in
       if Json.is_undefined topic then None
       else if Json.is_null topic then Some None
       else Some (Some (Json.to_text topic)));
    category = filter "category" (fun name -> Validate.category name);
    source = filter "source" (fun name -> Validate.source name);
    prefix = text_field json "prefix";
    raw_fts = Json.is_truthy (Json.get json "fts");
    limit = Option.fold (number_field json "limit") ~some:Slice.whole ~none:d.limit;
    min_score = Option.value (number_field json "minScore") ~default:d.min_score;
  }
