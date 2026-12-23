(** Honest mutations: each verb leaves a different trace in the lineage. *)

let keep given current = match given with Some _ -> given | None -> current

let confirm db id ~provenance ~now =
  Nearby.transaction db (fun _ ->
      let current = Store.active db id ~now in
      (* 0.3 * 1 + 0.7 * c, evaluated without fused rounding. *)
      let certainty = Num.min 0.99 (0.3 +. Num.unfused (0.7 *. current.certainty)) in
      Db.run db
        "UPDATE beliefs SET certainty = ?, evidence = ?, verified_at = ?, provenance = ? WHERE id = ?"
        [
          Db.of_real certainty;
          Db.of_int (Num.plus current.evidence 1);
          Db.of_real now;
          Db.of_text_opt (keep provenance current.provenance);
          Db.of_int id;
        ];
      Store.active db id ~now)

let defer db id ~until ~provenance ~now =
  Nearby.transaction db (fun _ ->
      let current = Store.active db id ~now in
      Db.run db "UPDATE beliefs SET deferred_until = ?, verified_at = ?, provenance = ? WHERE id = ?"
        [
          Db.of_real until;
          Db.of_real now;
          Db.of_text_opt (keep provenance current.provenance);
          Db.of_int id;
        ];
      Store.active db id ~now)

let forget db id ~successor ~provenance ~now =
  Nearby.transaction db (fun write ->
      let current = Store.active db id ~now in
      Option.iter (fun next -> ignore (Store.active db next ~now)) successor;
      Db.run db
        "UPDATE beliefs SET superseded_by = ?, superseded_reason = 'forgotten', verified_at = ?, \
         provenance = ? WHERE id = ?"
        [
          Db.of_int (Option.value successor ~default:id);
          Db.of_real now;
          Db.of_text_opt (keep provenance current.provenance);
          Db.of_int id;
        ];
      Nearby.removed write ~id:current.id ~normalized:current.normalized;
      Store.reload db id ~now ~action:"Forgotten")

let supersede db write (belief : Belief.t) ~by ~reason ~now =
  Nearby.removed write ~id:belief.id ~normalized:belief.normalized;
  Db.run db
    "UPDATE beliefs SET superseded_by = ?, superseded_reason = ?, verified_at = ? WHERE id = ?"
    [ Db.of_int by; Db.of_text reason; Db.of_real now; Db.of_int belief.id ]

let insert db write (prepared : Store.prepared) ~source ~category ~certainty ~evidence ~provenance
    ~topic ~now =
  let id =
    Store.insert db prepared ~source ~category ~certainty ~evidence ~provenance ~topic ~now
  in
  Nearby.added write ~id ~normalized:prepared.normalized ~vector:prepared.vector;
  id

type correction = {
  claim : string;
  source : Kinds.source option;
  category : Kinds.category option;
  certainty : float option;
  provenance : string option;
  topic : string option;
}

type corrected = { belief : Belief.t; superseded_id : int; proximity : Proximity.near list }

let correct db id (input : correction) ~proximity ~now =
  Validate.topic input.topic;
  let prepared = Store.prepare input.claim in
  let belief =
    Nearby.transaction db (fun write ->
        let current = Store.active db id ~now in
        let source = Option.value input.source ~default:current.source in
        let category = Option.value input.category ~default:current.category in
        let unchanged given current = match given with None -> true | Some v -> v = current in
        if
          prepared.normalized = current.normalized
          && source = current.source && category = current.category
          && (input.topic = None || input.topic = current.topic)
          && unchanged input.certainty current.certainty
        then
          match input.provenance with
          | None -> current
          | provenance ->
              Db.run db "UPDATE beliefs SET provenance = ? WHERE id = ?"
                [ Db.of_text_opt provenance; Db.of_int id ];
              Store.reload db id ~now ~action:"Corrected"
        else
          let next =
            insert db write prepared ~source ~category
              ~certainty:(Remember.certainty_for source input.certainty)
              ~evidence:1
              ~provenance:(keep input.provenance current.provenance)
              ~topic:(keep input.topic current.topic) ~now
          in
          supersede db write current ~by:next ~reason:"corrected" ~now;
          Store.inherit_origins db next [ id ];
          Store.reload db next ~now ~action:"Corrected")
  in
  {
    belief;
    superseded_id = id;
    proximity = (if proximity then Proximity.near db belief.id ~now else []);
  }

type merge = {
  ids : int list;
  claim : string option;
  source : Kinds.source option;
  category : Kinds.category option;
  certainty : float option;
  provenance : string option;
  topic : string option;
  successor : int option;
}

let distinct ids =
  let seen = Tbl.create () in
  List.iter (fun id -> Tbl.set seen id ()) ids;
  Tbl.keys seen

let merge db (input : merge) ~now =
  Validate.topic input.topic;
  let too_few () =
    Fault.raise_ Validation "Merging beliefs requires at least two distinct active beliefs."
  in
  let ids = distinct input.ids in
  (match (ids, input.successor) with
  | [], _ | [ _ ], None -> too_few ()
  | [ id ], Some successor when id = successor -> too_few ()
  | _ -> ());
  Nearby.transaction db (fun write ->
      let beliefs = List.map (fun id -> Store.active db id ~now) ids in
      let existing = Option.map (fun id -> Store.active db id ~now) input.successor in
      let primary : Belief.t =
        match existing with Some belief -> belief | None -> List.hd beliefs
      in
      let merged =
        List.filter
          (fun (belief : Belief.t) ->
            match existing with Some kept -> belief.id <> kept.id | None -> true)
          beliefs
      in
      let evidence =
        List.fold_left
          (fun sum (belief : Belief.t) -> Num.plus sum belief.evidence)
          (match existing with Some kept -> kept.evidence | None -> 0)
          merged
      in
      let source = Option.value input.source ~default:primary.source in
      let certainty =
        Validate.certainty
          (match input.certainty with
          | Some certainty -> certainty
          | None ->
              List.fold_left
                (fun best (belief : Belief.t) -> Num.max best belief.certainty)
                (Num.max (Kinds.initial_certainty source) primary.certainty)
                beliefs)
      in
      let provenance =
        match input.provenance with
        | Some _ as given -> given
        | None ->
            let shared (belief : Belief.t) = belief.provenance = primary.provenance in
            if List.for_all shared beliefs then primary.provenance else None
      in
      let successor =
        match existing with
        | Some kept ->
            if input.topic <> None then
              Db.run db "UPDATE beliefs SET topic = ? WHERE id = ?"
                [ Db.of_text_opt input.topic; Db.of_int kept.id ];
            Db.run db "UPDATE beliefs SET evidence = ?, certainty = ?, provenance = ? WHERE id = ?"
              [
                Db.of_int evidence;
                Db.of_real certainty;
                Db.of_text_opt provenance;
                Db.of_int kept.id;
              ];
            kept.id
        | None ->
            let claim =
              match input.claim with
              | Some claim -> claim
              | None -> Text.concat " / " (List.map (fun (b : Belief.t) -> b.claim) beliefs)
            in
            insert db write (Store.prepare claim) ~source
              ~category:(Option.value input.category ~default:primary.category)
              ~certainty ~evidence ~provenance
              ~topic:(keep input.topic primary.topic) ~now
      in
      List.iter (fun belief -> supersede db write belief ~by:successor ~reason:"merged" ~now) merged;
      Store.inherit_origins db successor (List.map (fun (belief : Belief.t) -> belief.id) merged);
      Store.reload db successor ~now ~action:"Merged")

let c_id = Db.col 0 "id"
let c_normalized = Db.col 1 "claim_normalized"

(** Hard-deletes the whole lineage; returns the erased ids. *)
let erase db id =
  Nearby.transaction db (fun write ->
      match Store.lineage_ids db id with
      | [] -> []
      | ids ->
          let list = Db.of_text ("[" ^ Text.concat "," (List.map string_of_int ids) ^ "]") in
          Db.run db
            "DELETE FROM dismissals WHERE belief_a IN (SELECT value FROM json_each(?)) OR belief_b \
             IN (SELECT value FROM json_each(?))"
            [ list; list ];
          Db.iter db
            "SELECT id, claim_normalized FROM beliefs WHERE id IN (SELECT value FROM json_each(?)) AND \
             superseded_by IS NULL"
            [ list ]
            (fun row ->
              Nearby.removed write ~id:(Db.int row c_id) ~normalized:(Db.text row c_normalized));
          Db.run db "DELETE FROM beliefs WHERE id IN (SELECT value FROM json_each(?))" [ list ];
          ids)
