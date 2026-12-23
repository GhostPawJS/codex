(** Similar and identical active beliefs, for every write and proximity search.

    A first search passes over the stored beliefs. If the next one finds the database unchanged, it
    keeps what it reads, and the ones after it read memory. That is only trusted while SQLite's own
    change counters stand still, and follows the writes made here. *)

type revision = { total : float; version : int }

type snapshot = {
  mutable revision : revision;
  neighbours : Neighbours.t;
  mutable claims : (string, int list) Tbl.t option;
      (** active beliefs by normalized claim, in id order, once a second write asks for them *)
}

type memory =
  | Scanned of revision  (** searched then without keeping anything *)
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

(** What was remembered, if nothing has changed since, and the revision that is current. *)
let recollect db =
  let now = revision db in
  match Slot.find memories db with
  | Some ((Scanned revision | Known { revision; _ }) as memory) when is_same revision now ->
      (Some memory, now)
  | _ -> (None, now)

let c_id = Db.col 0 "id"
let c_normalized = Db.col 1 "claim_normalized"
let c_embedding = Db.col 1 "embedding"

let load db revision =
  let snapshot = { revision; neighbours = Neighbours.create (); claims = None } in
  Db.iter db Scan.sql [] (fun row ->
      Neighbours.add snapshot.neighbours (Db.int row c_id) (Db.vec row c_embedding));
  Slot.set memories db (Known snapshot);
  snapshot

let search db snapshot vector ~threshold =
  if Neighbours.is_regular vector then Neighbours.search snapshot.neighbours vector ~threshold
  else Scan.run db vector ~threshold

(** Nothing is kept while a caller's own transaction is open, which may roll back unnoticed. *)
let matches db vector ~threshold =
  if not (Db.is_idle db) then Scan.run db vector ~threshold
  else
    match recollect db with
    | Some (Known snapshot), _ -> search db snapshot vector ~threshold
    | Some (Scanned _), now -> search db (load db now) vector ~threshold
    | None, now ->
        Slot.set memories db (Scanned now);
        Scan.run db vector ~threshold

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

type change = Removed of { id : int; normalized : string } | Added of { id : int; normalized : string; vector : Vec.t }

(** A write in progress: the memory found valid within it, and what it does to active beliefs. *)
type write = { idle : bool; mutable memory : memory option; mutable changes : change list }

let removed write ~id ~normalized = write.changes <- Removed { id; normalized } :: write.changes
let added write ~id ~normalized ~vector = write.changes <- Added { id; normalized; vector } :: write.changes

let apply { neighbours; claims; _ } = function
  | Added { id; normalized; vector } ->
      Neighbours.add neighbours id (Some vector);
      Option.iter (fun claims -> Tbl.set claims normalized (ids_of claims normalized @ [ id ])) claims
  | Removed { id; normalized } ->
      Neighbours.remove neighbours id;
      Option.iter
        (fun claims ->
          Tbl.set claims normalized (List.filter (( <> ) id) (ids_of claims normalized)))
        claims

(** Has the memory follow a committed write, instead of everything being read again. *)
let follow db changes memory =
  match (revision db, memory) with
  | now, Scanned before -> if now.version = before.version then Slot.set memories db (Scanned now)
  | now, Known snapshot ->
      if now.version = snapshot.revision.version && Option.is_some (Slot.find memories db) then (
        List.iter (apply snapshot) (List.rev changes);
        if not (Neighbours.is_worn snapshot.neighbours) then snapshot.revision <- now)
  (* Another connection may have locked the file since. The write is committed all the same, and the
     memory, whose revision has passed, is no longer used. *)
  | exception _ -> ()

(** Like {!Db.transaction}, for a [body] that reports what it does to active beliefs. *)
let transaction db body =
  let write = { idle = Db.is_idle db; memory = None; changes = [] } in
  let result =
    Db.transaction db (fun () ->
        if write.idle then write.memory <- fst (recollect db);
        body write)
  in
  Option.iter (follow db write.changes) write.memory;
  result

(** Has the memory outlast a single statement that does not touch beliefs. *)
let unrelated db run =
  let memory = if Db.is_idle db then fst (recollect db) else None in
  let result = run () in
  Option.iter (follow db []) memory;
  result

let sql_identical =
  "SELECT id FROM beliefs WHERE claim_normalized = ? AND superseded_by IS NULL ORDER BY id LIMIT 1"

let identical db write normalized =
  match write.memory with
  | Some (Known snapshot) -> List.nth_opt (ids_of (claims db snapshot) normalized) 0
  | _ -> Db.one db sql_identical [ Db.of_text normalized ] (fun row -> Db.int row c_id)

(** The first active belief with the same normalized claim, else every match in id order.
    Runs inside the write transaction, whose snapshot then follows the write. *)
let probe write db ~normalized ~vector ~duplicate ~near ~threshold =
  match if duplicate then identical db write normalized else None with
  | Some _ as existing -> (existing, [])
  | None when not near -> (None, [])
  | None -> (
      match write.memory with
      | Some (Known snapshot) -> (None, search db snapshot vector ~threshold)
      | Some (Scanned revision) ->
          let snapshot = load db revision in
          write.memory <- Some (Known snapshot);
          (None, search db snapshot vector ~threshold)
      | None ->
          if write.idle then write.memory <- Some (Scanned (revision db));
          (None, Scan.run db vector ~threshold))
