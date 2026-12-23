(** Capturing beliefs. *)

type input = {
  claim : string;
  source : Kinds.source;
  category : Kinds.category;
  certainty : float option;
  provenance : string option;
  topic : string option;
  allow_duplicate : bool;
}

type result = { belief : Belief.t; duplicate : bool; proximity : Proximity.near list }

let certainty_for source certainty =
  Validate.certainty (match certainty with Some c -> c | None -> Kinds.initial_certainty source)

(** Reuses an active duplicate, updating only the labels that were supplied. *)
let reuse db id input ~now =
  if input.topic <> None then
    Db.run db "UPDATE beliefs SET topic = ? WHERE id = ?"
      [ Db.of_text_opt input.topic; Db.of_int id ];
  if input.provenance <> None then
    Db.run db "UPDATE beliefs SET provenance = ? WHERE id = ?"
      [ Db.of_text_opt input.provenance; Db.of_int id ];
  Store.reload db id ~now ~action:"Duplicate"

let create db input (prepared : Store.prepared) ~certainty ~now : Belief.t =
  let id =
    Store.insert db prepared ~source:input.source ~category:input.category ~certainty ~evidence:1
      ~provenance:input.provenance ~topic:input.topic ~now
  in
  {
    id;
    claim = Text.stored input.claim;
    normalized = prepared.normalized;
    certainty;
    evidence = 1;
    source = input.source;
    category = input.category;
    created_at = now;
    verified_at = now;
    superseded_by = None;
    provenance = Option.map Text.stored input.provenance;
    (* Kept as JSON, which has room for what follows a NUL. *)
    origins = List.map Text.well_formed (Option.to_list input.provenance);
    deferred_until = None;
    topic = Option.map Text.stored input.topic;
    freshness = 1.;
  }

let check input =
  Validate.topic input.topic;
  Validate.claim input.claim;
  certainty_for input.source input.certainty

let run db input ~proximity ~now =
  let certainty = check input in
  let prepared = Store.prepare input.claim in
  let belief, duplicate, matches =
    Nearby.transaction db (fun write ->
        let known = if input.allow_duplicate then None else Store.same_claim db prepared.normalized in
        match known with
        | Some id -> (reuse db id input ~now, true, [])
        | None ->
            let matches =
              if proximity then
                Nearby.matches_within write db prepared.vector ~threshold:Proximity.threshold
              else []
            in
            let belief = create db input prepared ~certainty ~now in
            Nearby.added write belief.id prepared.vector;
            (belief, false, matches))
  in
  if duplicate then { belief; duplicate; proximity = [] }
  else
    let limit = Proximity.default_limit in
    { belief; duplicate; proximity = Proximity.closest db belief.id matches ~limit ~now }
