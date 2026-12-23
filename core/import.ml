(** Atomic batch capture. *)

type item = { index : int; id : int option; duplicate : bool; error : string option }
type result = { committed : bool; dry_run : bool; items : item list }

let rolled_back = "Batch rolled back because another item failed."
let failed item = match item.error with Some error -> error <> "" | None -> false

let c_id = Db.col 0 "id"
let c_normalized = Db.col 1 "claim_normalized"

(* One pass over the active claims replaces a table scan per imported item. *)
let active_claims db =
  let known = Tbl.create () in
  Db.iter db "SELECT id, claim_normalized FROM beliefs WHERE superseded_by IS NULL ORDER BY id" []
    (fun row ->
      let normalized = Db.text row c_normalized in
      if not (Tbl.mem known normalized) then Tbl.set known normalized (Db.int row c_id));
  known

(** Imports decoded items; [decode] raises for a malformed one. Dry-run ids are provisional. *)
let run db inputs ~decode ~dry_run ~now =
  let items = ref [] in
  let capture known index raw =
    match
      let input : Remember.input = decode raw in
      let certainty = Remember.check input in
      let prepared = Store.prepare input.claim in
      let existing =
        if input.allow_duplicate then None else Tbl.find known prepared.normalized
      in
      match existing with
      | Some id -> ((Remember.reuse db id input ~now).id, true)
      | None ->
          let belief = Remember.create db input prepared ~certainty ~now in
          if not (Tbl.mem known prepared.normalized) then
            Tbl.set known prepared.normalized belief.id;
          (belief.id, false)
    with
    | id, duplicate -> { index; id = Some id; duplicate; error = None }
    (* SQLite may already have ended the transaction; going on would commit the rest singly. *)
    | exception error when Fault.is_storage error -> Fault.rethrow error
    | exception error ->
        { index; id = None; duplicate = false; error = Some (Fault.message error) }
  in
  match
    Db.attempt db (fun () ->
        let known = if List.is_empty inputs then Tbl.create () else active_claims db in
        items := List.mapi (capture known) inputs;
        not (dry_run || List.exists failed !items))
  with
  | true -> { committed = true; dry_run; items = !items }
  | false ->
      let items =
        if List.exists failed !items then
          List.map
            (fun item ->
              let error = match item.error with None -> Some rolled_back | error -> error in
              { index = item.index; id = None; duplicate = false; error })
            !items
        else !items
      in
      { committed = false; dry_run; items }

(** Parses a JSON array or JSON Lines; malformed lines report their 1-based number. *)
let parse text =
  let trimmed = Text.trim text in
  if trimmed = "" then []
  else if Text.starts_with trimmed "[" then
    match Json.parse trimmed with
    | json -> Json.items json
    | exception _ -> Fault.raise_ Validation "Invalid JSON array."
  else
    Text.lines text
    |> List.mapi (fun index line ->
           if Text.is_blank line then None
           else
             match Json.parse line with
             | json -> Some json
             | exception _ ->
                 Fault.raise_ Validation ("Invalid JSON on line " ^ string_of_int (index + 1) ^ "."))
    |> List.filter_map Fun.id
