(** Similarity search in memory. Products of single-precision weights are exact and added in the
    order of the dimensions, so the scores are those of {!Vec.similarity}. *)

type t = {
  ids : int Column.t;  (** ascending; a belief's place in here is its slot *)
  norms : float Column.t;  (** squared; {!gone} for a removed belief *)
  vectors : Vectors.t;
  mutable removed : int;
  mutable is_disordered : bool;  (** SQLite gave the id of an erased belief to a new one *)
}

let gone = -1.

let create () =
  {
    ids = Column.create ();
    norms = Column.create ();
    vectors = Vectors.create ();
    removed = 0;
    is_disordered = false;
  }

let is_nan (value : float) = value <> value

(* NaN, on either side, is not below anything. *)
let is_similar similarity ~threshold =
  similarity >= threshold || is_nan similarity || is_nan threshold

(** Whether {!search} can answer for this vector; only damaged or foreign ones differ. *)
let is_regular vector =
  Vec.length vector = Embedding.dimension && Num.is_finite (Vec.norm2 vector)

let nothing = Vec.unit_of (Array.make Embedding.dimension 0.)

(** Files a belief whose vector, if it has a usable one, starts [~at] a place of [vector]. *)
let add t id vector ~at =
  let slot = Column.length t.ids in
  let vector, at =
    match vector with
    | Some vector when Vec.length vector >= at + Embedding.dimension -> (vector, at)
    | _ -> (nothing, 0)
  in
  let norm = Vectors.add t.vectors vector ~at in
  if slot > 0 && id <= Column.get t.ids (slot - 1) then t.is_disordered <- true;
  Column.add t.ids id;
  Column.add t.norms norm

let remove t id =
  let rec find low high =
    if low >= high then low
    else
      let middle = (low + high) / 2 in
      if Column.get t.ids middle < id then find (middle + 1) high else find low middle
  in
  let slot = find 0 (Column.length t.ids) in
  if slot < Column.length t.ids && Column.get t.ids slot = id then (
    Column.set t.norms slot gone;
    t.removed <- t.removed + 1)

(** Whether to start anew: ids are out of order, or so many beliefs were removed that it pays off. *)
let is_worn t = t.is_disordered || (t.removed > 1000 && 2 * t.removed > Column.length t.ids)

(** The beliefs at least [threshold] similar to a regular vector, in id order. *)
let search t vector ~threshold =
  let norm = Vec.norm2 vector and dot = Vectors.dot t.vectors vector and found = ref [] in
  for slot = Column.length t.ids - 1 downto 0 do
    let other = Column.get t.norms slot in
    if other <> gone then
      let similarity =
        if norm = 0. || other = 0. then 0.
        else if Num.is_finite other then dot slot /. sqrt (norm *. other)
        else Num.nan
      in
      if is_similar similarity ~threshold then
        found := (Column.get t.ids slot, similarity) :: !found
  done;
  !found
