(** Similarity search over all active beliefs.

    Reading every embedding through JavaScript objects dominates a search, so a snapshot stays in
    memory per connection. It is only trusted while SQLite's own change counters stand still. *)

type revision = { total : float; version : int }

type snapshot = {
  mutable revision : revision;
  witness : Db.statement Db.weak;
      (** ends when the connection is closed or its content replaced, which the counters may miss;
          held weakly, as a statement keeps its connection alive *)
  ids : int array;
  vectors : Vec.t option array;
  norms : float array;
  mutable claims : (string, int list) Tbl.t option;
      (** active beliefs by normalized claim, in id order, once a second write asks for them *)
}

type snapshots

let snapshots : snapshots = [%mel.raw "new WeakMap()"]

external known : snapshots -> Db.t -> snapshot option = "get" [@@mel.send] [@@mel.return undefined_to_opt]
external keep : snapshots -> Db.t -> snapshot -> unit = "set" [@@mel.send]
external push : 'a array -> 'a -> unit = "push" [@@mel.send]
external remove : 'a array -> int -> int -> unit = "splice" [@@mel.send]

(* A caller's own transaction may roll back without touching either counter. *)
let is_idle : Db.t -> bool = [%mel.raw "db => db.isTransaction === false"]
let c_total = Db.col 0 "n"
let c_version = Db.col 1 "v"

let revision db =
  match
    Db.one db "SELECT total_changes() AS n, data_version AS v FROM pragma_data_version" []
      (fun row -> { total = Db.real row c_total; version = Db.int row c_version })
  with
  | Some revision -> revision
  | None -> { total = -1.; version = -1 }

(** Without its witness, which may have been collected, a snapshot cannot be trusted any more. *)
let is_witnessed snapshot =
  match Db.deref snapshot.witness with
  | None -> false
  | Some statement -> ( match Db.get statement [||] with _ -> true | exception _ -> false)

let is_current snapshot { total; version } =
  snapshot.revision.total = total
  && snapshot.revision.version = version
  && is_witnessed snapshot

let push_vector snapshot id vector =
  push snapshot.ids id;
  push snapshot.vectors vector;
  push snapshot.norms (match vector with Some vector -> Vec.norm2 vector | None -> 0.)

let c_id = Db.col 0 "id"
let c_normalized = Db.col 1 "claim_normalized"
let c_embedding = Db.col 1 "embedding"

let load db revision =
  let witness = Db.weak (Db.prepare db "SELECT 1") in
  let snapshot = { revision; witness; ids = [||]; vectors = [||]; norms = [||]; claims = None } in
  Db.iter db "SELECT id, embedding FROM beliefs WHERE superseded_by IS NULL ORDER BY id" []
    (fun row -> push_vector snapshot (Db.int row c_id) (Db.vec row c_embedding));
  snapshot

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

let current db =
  if not (is_idle db) then load db { total = 0.; version = 0 }
  else
    let revision = revision db in
    match known snapshots db with
    | Some snapshot when is_current snapshot revision -> snapshot
    | _ ->
        let snapshot = load db revision in
        keep snapshots db snapshot;
        snapshot

(** Every active belief at least [threshold] similar, in id order. *)
let search snapshot vector ~threshold =
  (* NaN, on either side, is not below anything. Melange would compile [not (a < b)] to [a >= b]. *)
  let is_open = threshold <> threshold in
  let positions, values = Vec.nonzero vector in
  let norm = Vec.norm2 vector and size = Vec.length vector and found = ref [] in
  for index = 0 to Array.length snapshot.ids - 1 do
    let similarity =
      match Array.unsafe_get snapshot.vectors index with
      | Some other when Vec.length other = size ->
          let dot = ref 0. in
          for k = 0 to Array.length positions - 1 do
            dot := !dot +. (Array.unsafe_get values k *. Vec.get other (Array.unsafe_get positions k))
          done;
          let other_norm = Array.unsafe_get snapshot.norms index in
          if norm = 0. || other_norm = 0. then 0. else !dot /. sqrt (norm *. other_norm)
      | _ -> 0.
    in
    if similarity >= threshold || similarity <> similarity || is_open then
      found := (Array.unsafe_get snapshot.ids index, similarity) :: !found
  done;
  List.rev !found

type change = Removed of Belief.t | Added of { id : int; normalized : string; vector : Vec.t }

(** A write in progress: the snapshot found valid within it, and what it does to active beliefs. *)
type write = { idle : bool; mutable trusted : snapshot option; mutable changes : change list }

let removed write belief = write.changes <- Removed belief :: write.changes
let added write ~id ~normalized ~vector = write.changes <- Added { id; normalized; vector } :: write.changes

(** Where [id] is, or belongs, in the ascending [ids]. *)
let position ids id =
  let rec search low high =
    if low >= high then low
    else
      let middle = (low + high) / 2 in
      if Array.unsafe_get ids middle < id then search (middle + 1) high else search low middle
  in
  search 0 (Array.length ids)

let apply snapshot = function
  | Added { id; normalized; vector } ->
      push_vector snapshot id (Some vector);
      Option.iter
        (fun claims -> Tbl.set claims normalized (ids_of claims normalized @ [ id ]))
        snapshot.claims
  | Removed { id; normalized; _ } ->
      let at = position snapshot.ids id in
      if at < Array.length snapshot.ids && snapshot.ids.(at) = id then (
        remove snapshot.ids at 1;
        remove snapshot.vectors at 1;
        remove snapshot.norms at 1);
      Option.iter
        (fun claims ->
          Tbl.set claims normalized (List.filter (( <> ) id) (ids_of claims normalized)))
        snapshot.claims

(** Like {!Db.transaction}. Once it is committed, a snapshot that was valid throughout follows the
    reported changes, instead of everything being read again. *)
let transaction db body =
  let write = { idle = is_idle db; trusted = None; changes = [] } in
  let result =
    Db.transaction db (fun () ->
        (if write.idle then
           match known snapshots db with
           | Some snapshot when is_current snapshot (revision db) ->
               write.trusted <- Some snapshot
           | _ -> ());
        body write)
  in
  (match write.trusted with
  | None -> ()
  | Some snapshot -> (
      match revision db with
      | now ->
          if now.version = snapshot.revision.version && is_witnessed snapshot then (
            List.iter (apply snapshot) (List.rev write.changes);
            snapshot.revision <- now)
      (* Another connection may have locked the file since. The write is committed all the same, and
         the snapshot, whose revision has passed, is read again when it is needed. *)
      | exception _ -> ()));
  result

let probe_sql =
  "SELECT id FROM beliefs WHERE claim_normalized = ? AND superseded_by IS NULL ORDER BY id LIMIT 1"

(** The first active belief with the same normalized claim, else every match in id order.
    Runs inside the write transaction, whose snapshot then follows the write. *)
let probe write db ~normalized ~vector ~duplicate ~near ~threshold =
  let existing =
    if not duplicate then None
    else
      match write.trusted with
      | Some snapshot -> List.nth_opt (ids_of (claims db snapshot) normalized) 0
      | None -> Db.one db probe_sql [ Db.of_text normalized ] (fun row -> Db.int row c_id)
  in
  match existing with
  | Some _ -> (existing, [])
  | None when not near -> (None, [])
  | None ->
      let snapshot =
        match write.trusted with
        | Some snapshot -> snapshot
        | None ->
            let snapshot = load db (revision db) in
            if write.idle then (
              keep snapshots db snapshot;
              write.trusted <- Some snapshot);
            snapshot
      in
      (None, search snapshot vector ~threshold)

let matches db vector ~threshold = search (current db) vector ~threshold
