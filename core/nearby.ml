(** Similar and identical active beliefs, for every write and proximity search.

    What a connection has read stays in memory for its next search. It is only trusted while
    SQLite's own change counters stand still, and follows the writes made here. *)

type revision = { total : float; version : int }

type snapshot = {
  mutable revision : revision;
  neighbours : Neighbours.t;
  mutable claims : (string, int list) Tbl.t option;
      (** active beliefs by normalized claim, in id order, once a second write asks for them *)
}

type memory =
  | Scanned  (** searched once without keeping anything; another search shall keep it *)
  | Known of snapshot

let memories : memory Slot.t = Slot.create ()
let c_total = Db.col 0 "n"
let c_version = Db.col 1 "v"

let revision db =
  match
    Db.one db "SELECT total_changes() AS n, data_version AS v FROM pragma_data_version" []
      (fun row -> { total = Db.real row c_total; version = Db.int row c_version })
  with
  | Some revision -> revision
  | None -> { total = -1.; version = -1 }

let is_same a b = a.total = b.total && a.version = b.version

let known db =
  match Slot.find memories db with
  | Some (Known snapshot) when is_same snapshot.revision (revision db) -> Some snapshot
  | _ -> None

let c_id = Db.col 0 "id"
let c_normalized = Db.col 1 "claim_normalized"
let c_embedding = Db.col 1 "embedding"

(** Not kept while a caller's own transaction is open, which may roll back unnoticed. *)
let load db ~idle =
  let snapshot = { revision = revision db; neighbours = Neighbours.create (); claims = None } in
  Db.iter db Scan.sql [] (fun row ->
      Neighbours.add snapshot.neighbours (Db.int row c_id) (Db.vec row c_embedding));
  if idle then Slot.set memories db (Known snapshot);
  snapshot

(** Whether to search in one pass, which is quicker than keeping everything for one search. *)
let is_first db ~idle =
  (not idle)
  ||
  match Slot.find memories db with
  | Some Scanned -> false
  | _ ->
      Slot.set memories db Scanned;
      true

let search db snapshot vector ~threshold =
  if Neighbours.is_regular vector then Neighbours.search snapshot.neighbours vector ~threshold
  else Scan.run db vector ~threshold

let matches db vector ~threshold =
  let idle = Db.is_idle db in
  match if idle then known db else None with
  | Some snapshot -> search db snapshot vector ~threshold
  | None when is_first db ~idle -> Scan.run db vector ~threshold
  | None -> search db (load db ~idle) vector ~threshold

let ids_of claims normalized = Option.value (Tbl.find claims normalized) ~default:[]

let claims db snapshot =
  match snapshot.claims with
  | Some claims -> claims
  | None ->
      let claims = Tbl.create () in
      Db.iter db
        "SELECT id, claim_normalized FROM beliefs WHERE superseded_by IS NULL ORDER BY id DESC" []
        (fun row ->
          let normalized = Db.text row c_normalized in
          Tbl.set claims normalized (Db.int row c_id :: ids_of claims normalized));
      snapshot.claims <- Some claims;
      claims

(* {1 Writes} *)

type change = Removed of Belief.t | Added of { id : int; normalized : string; vector : Vec.t }

(** A write in progress: the snapshot found valid within it, and what it does to active beliefs. *)
type write = { idle : bool; mutable trusted : snapshot option; mutable changes : change list }

let removed write belief = write.changes <- Removed belief :: write.changes
let added write ~id ~normalized ~vector = write.changes <- Added { id; normalized; vector } :: write.changes

let apply { neighbours; claims; _ } = function
  | Added { id; normalized; vector } ->
      Neighbours.add neighbours id (Some vector);
      Option.iter (fun claims -> Tbl.set claims normalized (ids_of claims normalized @ [ id ])) claims
  | Removed { id; normalized; _ } ->
      Neighbours.remove neighbours id;
      Option.iter
        (fun claims ->
          Tbl.set claims normalized (List.filter (( <> ) id) (ids_of claims normalized)))
        claims

(** Has what is known follow a committed write, instead of everything being read again. *)
let follow db write snapshot =
  match revision db with
  | now ->
      if now.version = snapshot.revision.version && Option.is_some (Slot.find memories db) then (
        List.iter (apply snapshot) (List.rev write.changes);
        if not (Neighbours.is_worn snapshot.neighbours) then snapshot.revision <- now)
  (* Another connection may have locked the file since. The write is committed all the same, and the
     snapshot, whose revision has passed, is read again when it is needed. *)
  | exception _ -> ()

(** Like {!Db.transaction}, for a [body] that reports what it does to active beliefs. *)
let transaction db body =
  let write = { idle = Db.is_idle db; trusted = None; changes = [] } in
  let result =
    Db.transaction db (fun () ->
        if write.idle then write.trusted <- known db;
        body write)
  in
  Option.iter (follow db write) write.trusted;
  result

let sql_identical =
  "SELECT id FROM beliefs WHERE claim_normalized = ? AND superseded_by IS NULL ORDER BY id LIMIT 1"

let identical db write normalized =
  match write.trusted with
  | Some snapshot -> List.nth_opt (ids_of (claims db snapshot) normalized) 0
  | None -> Db.one db sql_identical [ Db.of_text normalized ] (fun row -> Db.int row c_id)

(** The first active belief with the same normalized claim, else every match in id order.
    Runs inside the write transaction, whose snapshot then follows the write. *)
let probe write db ~normalized ~vector ~duplicate ~near ~threshold =
  match if duplicate then identical db write normalized else None with
  | Some _ as existing -> (existing, [])
  | None when not near -> (None, [])
  | None -> (
      match write.trusted with
      | Some snapshot -> (None, search db snapshot vector ~threshold)
      | None when is_first db ~idle:write.idle -> (None, Scan.run db vector ~threshold)
      | None ->
          let snapshot = load db ~idle:write.idle in
          if write.idle then write.trusted <- Some snapshot;
          (None, search db snapshot vector ~threshold))
