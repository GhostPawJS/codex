(** A stored belief together with the freshness derived at read time. *)

open Kinds

type t = {
  id : int;
  claim : string;
  normalized : string;
  certainty : float;
  evidence : int;
  source : source;
  category : category;
  created_at : float;
  verified_at : float;
  superseded_by : int option;
  provenance : string option;
  origins : string list;
  deferred_until : float option;
  topic : string option;
  freshness : float;
}

let day_ms = 86_400_000.
let half_life_days = 90.

(** Exponential forgetting; every confirmation slows the decay. *)
let freshness ~now ~verified_at ~evidence =
  let age_days = Num.max 0. (now -. verified_at) /. day_ms in
  let inertia = sqrt (float_of_int (if evidence < 1 then 1 else evidence)) in
  Num.exp (-.age_days /. (half_life_days *. inertia))

(** Certainty-only tier; integrity counts these. *)
let tier certainty = if certainty >= 0.7 then Strong else if certainty >= 0.4 then Fading else Faint

let integrity_tier t = tier t.certainty
let strength t = if t.certainty >= 0.4 && t.freshness >= 0.7 then Strong else tier t.certainty
let is_active t = match t.superseded_by with None -> true | Some _ -> false
let last_changed_at t = Num.max t.created_at t.verified_at

(* {1 Row mapping} — the embedding is deliberately never part of a record read. *)

let columns =
  "id, claim, claim_normalized, certainty, evidence, source, category, created_at, verified_at, \
   superseded_by, provenance, provenance_sources, deferred_until, topic"

let c_id = Db.col 0 "id"
let c_claim = Db.col 1 "claim"
let c_normalized = Db.col 2 "claim_normalized"
let c_certainty = Db.col 3 "certainty"
let c_evidence = Db.col 4 "evidence"
let c_source = Db.col 5 "source"
let c_category = Db.col 6 "category"
let c_created = Db.col 7 "created_at"
let c_verified = Db.col 8 "verified_at"
let c_superseded = Db.col 9 "superseded_by"
let c_provenance = Db.col 10 "provenance"
let c_origins = Db.col 11 "provenance_sources"
let c_deferred = Db.col 12 "deferred_until"
let c_topic = Db.col 13 "topic"

(* CHECK constraints guarantee the vocabularies, so the fallbacks are unreachable. *)
let source_at row col =
  match source_of_name (Db.text row col) with Some source -> source | None -> Explicit

let category_at row col =
  match category_of_name (Db.text row col) with Some category -> category | None -> Custom

(** Claims with an entity whose first word the search index may split differently than {!Text.tokens}.
    An index has the same condition, word for word, so that no search needs to read every claim. *)
let has_foreign_entity = "length(claim) <> length(CAST(claim AS BLOB)) AND instr(claim, ':') > 0"

let parse_origins ~provenance = function
  | Some "[]" -> []
  | None | Some "" -> ( match provenance with None -> [] | Some origin -> [ origin ])
  | Some json -> List.map Json.to_text (Json.items (Json.parse json))

let of_row ~now row =
  let provenance = Db.text_opt row c_provenance in
  let evidence = Db.int row c_evidence in
  let verified_at = Db.real row c_verified in
  {
    id = Db.int row c_id;
    claim = Db.text row c_claim;
    normalized = Db.text row c_normalized;
    certainty = Db.real row c_certainty;
    evidence;
    source = source_at row c_source;
    category = category_at row c_category;
    created_at = Db.real row c_created;
    verified_at;
    superseded_by = Db.int_opt row c_superseded;
    provenance;
    origins = parse_origins ~provenance (Db.text_opt row c_origins);
    deferred_until = Db.real_opt row c_deferred;
    topic = Db.text_opt row c_topic;
    freshness = freshness ~now ~verified_at ~evidence;
  }
