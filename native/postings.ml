(** The beliefs that occupy one dimension, with their weights there, and running scores. *)

type t = { mutable slots : int array; mutable weights : floatarray; mutable count : int }
type scores = floatarray

let scores count = Float.Array.make count 0.
let score = Float.Array.unsafe_get
let create () = { slots = [||]; weights = Float.Array.create 0; count = 0 }

let grow t =
  let size = max 16 (2 * t.count) in
  let slots = Array.make size 0 and weights = Float.Array.create size in
  Array.blit t.slots 0 slots 0 t.count;
  Float.Array.blit t.weights 0 weights 0 t.count;
  t.slots <- slots;
  t.weights <- weights

let add t slot weight =
  if t.count = Array.length t.slots then grow t;
  Array.unsafe_set t.slots t.count slot;
  Float.Array.unsafe_set t.weights t.count weight;
  t.count <- t.count + 1

(** Adds each weight, times [factor], to the score of its belief. *)
let accumulate { slots; weights; count } factor scores =
  for index = 0 to count - 1 do
    let slot = Array.unsafe_get slots index in
    Float.Array.unsafe_set scores slot
      (Float.Array.unsafe_get scores slot +. (factor *. Float.Array.unsafe_get weights index))
  done
