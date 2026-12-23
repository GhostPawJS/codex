(** Atomic batch capture. *)

type item = { index : int; id : int option; duplicate : bool; error : string option }
type result = { committed : bool; dry_run : bool; items : item list }

let rolled_back = "Batch rolled back because another item failed."
let failed item = match item.error with Some error -> error <> "" | None -> false

(** Imports decoded items; [decode] raises for a malformed one. Dry-run ids are provisional. *)
let run db inputs ~decode ~dry_run ~now =
  let items = ref [] in
  let capture index raw =
    match
      let input : Remember.input = decode raw in
      let certainty = Remember.check input in
      let prepared = Store.prepare input.claim in
      let existing =
        if input.allow_duplicate then None else Store.same_claim db prepared.normalized
      in
      match existing with
      | Some id -> ((Remember.reuse db id input ~now).id, true)
      | None ->
          ((Remember.create db input prepared ~certainty ~now).id, false)
    with
    | id, duplicate -> { index; id = Some id; duplicate; error = None }
    (* SQLite may already have ended the transaction; going on would commit the rest singly. *)
    | exception error when Fault.is_storage error -> Fault.rethrow error
    | exception error when Fault.is_own error ->
        { index; id = None; duplicate = false; error = Some (Fault.message error) }
  in
  match
    Db.attempt db (fun () ->
        items := List.mapi capture inputs;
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
    | exception error when Fault.is_own error -> Fault.raise_ Validation "Invalid JSON array."
  else
    Text.lines text
    |> List.mapi (fun index line ->
           if Text.is_blank line then None
           else
             match Json.parse line with
             | json -> Some json
             | exception error when Fault.is_own error ->
                 Fault.raise_ Validation ("Invalid JSON on line " ^ string_of_int (index + 1) ^ "."))
    |> List.filter_map Fun.id
