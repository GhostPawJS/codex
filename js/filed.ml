(** Vectors filed under each dimension they occupy. A claim occupies few, so that is small, and a
    search only reads the dimensions of what it looks for. *)

type t = { dimensions : Postings.t array; mutable count : int }

let create () =
  { dimensions = Array.init Embedding.dimension (fun _ -> Postings.create ()); count = 0 }

(** Adds the vector that starts [~at] a place, under the next number. *)
let add t vector ~at =
  for dimension = 0 to Embedding.dimension - 1 do
    let weight = Vec.get vector (at + dimension) in
    if weight <> 0. then Postings.add (Array.unsafe_get t.dimensions dimension) t.count weight
  done;
  t.count <- t.count + 1

(** Prepares a search: the dot product of [vector] with the one of a number. *)
let dot { dimensions; count } vector =
  let scores = Postings.scores count in
  for dimension = 0 to Embedding.dimension - 1 do
    let weight = Vec.get vector dimension in
    if weight <> 0. then
      Postings.accumulate (Array.unsafe_get dimensions dimension) weight scores
  done;
  Postings.score scores
