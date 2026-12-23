(** The beliefs that occupy one dimension, with their weights there, and running scores. *)

type slots
type weights
type scores
type t = { mutable slots : slots; mutable weights : weights; mutable count : int }

external slots : int -> slots = "Int32Array" [@@mel.new]
external weights : int -> weights = "Float32Array" [@@mel.new]
external scores : int -> scores = "Float64Array" [@@mel.new]
external slot : slots -> int -> int = "" [@@mel.get_index]
external weight : weights -> int -> float = "" [@@mel.get_index]
external score : scores -> int -> float = "" [@@mel.get_index]
external set_slot : slots -> int -> int -> unit = "" [@@mel.set_index]
external set_weight : weights -> int -> float -> unit = "" [@@mel.set_index]
external set_score : scores -> int -> float -> unit = "" [@@mel.set_index]
external size : slots -> int = "length" [@@mel.get]
external copy_slots : slots -> slots -> unit = "set" [@@mel.send]
external copy_weights : weights -> weights -> unit = "set" [@@mel.send]

let create () = { slots = slots 0; weights = weights 0; count = 0 }

let grow t =
  let wider = 16 + (2 * t.count) in
  let more = slots wider and heavier = weights wider in
  copy_slots more t.slots;
  copy_weights heavier t.weights;
  t.slots <- more;
  t.weights <- heavier

let add t at value =
  if t.count = size t.slots then grow t;
  set_slot t.slots t.count at;
  set_weight t.weights t.count value;
  t.count <- t.count + 1

(** Adds each weight, times [factor], to the score of its belief. *)
let accumulate { slots; weights; count } factor scores =
  for index = 0 to count - 1 do
    let at = slot slots index in
    set_score scores at (score scores at +. (factor *. weight weights index))
  done
