(** Similarity search in memory.

    A claim occupies few of the dimensions of its embedding, so beliefs are filed under each
    dimension they occupy, and a search only reads the dimensions of what it looks for. Products of
    single-precision weights are exact, so the scores are those of {!Vec.similarity}. *)

type t = {
  ids : int Column.t;  (** ascending; a belief's place in here is its slot *)
  norms : float Column.t;  (** squared; {!gone} for a removed belief *)
  dimensions : Postings.t array;
  mutable removed : int;
  mutable is_disordered : bool;  (** SQLite gave the id of an erased belief to a new one *)
  mutable has_damaged : bool;  (** some vector holds infinity or NaN and resembles everything *)
}

let gone = -1.

let create () =
  {
    ids = Column.create ();
    norms = Column.create ();
    dimensions = Array.init Embedding.dimension (fun _ -> Postings.create ());
    removed = 0;
    is_disordered = false;
    has_damaged = false;
  }

let is_nan (value : float) = value <> value

(* NaN, on either side, is not below anything. *)
let is_similar similarity ~threshold =
  similarity >= threshold || is_nan similarity || is_nan threshold

(** Whether {!search} can answer for this vector; only damaged or foreign ones differ. *)
let is_regular vector =
  Vec.length vector = Embedding.dimension && Num.is_finite (Vec.norm2 vector)

let add t id vector =
  let slot = Column.length t.ids and norm = ref 0. in
  (match vector with
  | Some vector when Vec.length vector = Embedding.dimension ->
      Vec.iter_nonzero vector (fun dimension weight ->
          norm := !norm +. (weight *. weight);
          Postings.add (Array.unsafe_get t.dimensions dimension) slot weight)
  | _ -> ());
  if not (Num.is_finite !norm) then t.has_damaged <- true;
  if slot > 0 && id <= Column.get t.ids (slot - 1) then t.is_disordered <- true;
  Column.add t.ids id;
  Column.add t.norms !norm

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
  let count = Column.length t.ids in
  let scores = Postings.scores count and norm = ref 0. and found = ref [] in
  Vec.iter_nonzero vector (fun dimension weight ->
      norm := !norm +. (weight *. weight);
      Postings.accumulate (Array.unsafe_get t.dimensions dimension) weight scores);
  let is_every = threshold <= 0. || is_nan threshold || t.has_damaged in
  for slot = count - 1 downto 0 do
    let score = Postings.score scores slot in
    if score > 0. || is_every then
      let other = Column.get t.norms slot in
      if other <> gone then
        let similarity =
          if !norm = 0. || other = 0. then 0.
          else if Num.is_finite other then score /. sqrt (!norm *. other)
          else Num.nan
        in
        if is_similar similarity ~threshold then
          found := (Column.get t.ids slot, similarity) :: !found
  done;
  !found
