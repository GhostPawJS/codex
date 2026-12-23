(** Similar active beliefs, for every write and proximity search.

    What a search has read stays in memory for the next ones. Where a pass over the stored beliefs is
    quick, that starts with the second search that finds the database unchanged. The memory is only
    trusted while SQLite's own change counters stand still, and follows the writes made here. *)

type revision = { total : float; version : int }

type snapshot = { mutable revision : revision; neighbours : Neighbours.t }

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

let load db revision =
  let snapshot = { revision; neighbours = Neighbours.create () } in
  Scan.each db (Neighbours.add snapshot.neighbours);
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
    | None, now when Scan.is_quick ->
        Slot.set memories db (Scanned now);
        Scan.run db vector ~threshold
    | _, now -> search db (load db now) vector ~threshold

(* {1 Writes} *)

type change = Removed of int | Added of int * Vec.t

(** A write in progress: the memory found valid within it, and what it does to active beliefs. *)
type write = { idle : bool; mutable memory : memory option; mutable changes : change list }

let removed write id = write.changes <- Removed id :: write.changes
let added write id vector = write.changes <- Added (id, vector) :: write.changes

let apply neighbours = function
  | Added (id, vector) -> Neighbours.add neighbours id (Some vector) ~at:0
  | Removed id -> Neighbours.remove neighbours id

(** Has the memory follow a committed write, instead of everything being read again. *)
let follow db changes memory =
  match (revision db, memory) with
  | now, Scanned before -> if now.version = before.version then Slot.set memories db (Scanned now)
  | now, Known snapshot ->
      if now.version = snapshot.revision.version && Option.is_some (Slot.find memories db) then (
        List.iter (apply snapshot.neighbours) (List.rev changes);
        if not (Neighbours.is_worn snapshot.neighbours) then snapshot.revision <- now)
  (* Another connection may have locked the file since. The write is committed all the same, and the
     memory, whose revision has passed, is no longer used. *)
  | exception error when Fault.is_own error -> ()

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

(** Every match in id order, within a write, whose memory then follows it. *)
let matches_within write db vector ~threshold =
  match write.memory with
  | Some (Known snapshot) -> search db snapshot vector ~threshold
  | None when Scan.is_quick || not write.idle ->
      if write.idle then write.memory <- Some (Scanned (revision db));
      Scan.run db vector ~threshold
  | _ ->
      let snapshot = load db (revision db) in
      write.memory <- Some (Known snapshot);
      search db snapshot vector ~threshold
