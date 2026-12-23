(** Finds similar pairs among many embeddings.

    Vectors are indexed in blocks, one posting list per dimension, that stay in the cache while every
    later vector is compared with the whole block at once. *)

type ints
type floats

external ints : int -> ints = "Int32Array" [@@mel.new]
external floats : int -> floats = "Float64Array" [@@mel.new]
external int_at : ints -> int -> int = "" [@@mel.get_index]
external set_int : ints -> int -> int -> unit = "" [@@mel.set_index]
external at : floats -> int -> float = "" [@@mel.get_index]
external set : floats -> int -> float -> unit = "" [@@mel.set_index]
external clear : floats -> float -> unit = "fill" [@@mel.send]

let block_size = 2048

(** The occupied dimensions of a vector scaled to unit length; nothing if it cannot be. *)
let unit_of vector =
  let scale = 1. /. sqrt (Vec.norm2 vector) in
  if scale > 0. && scale < infinity then
    let dimensions, values = Vec.nonzero vector in
    (dimensions, Array.map (fun value -> value *. scale) values)
  else ([||], [||])

type block = { starts : ints; members : ints; weights : floats }

let index units ~first ~size ~width =
  let starts = ints (width + 2) and total = ref 0 in
  (* Counted two places ahead, so that filling leaves every list's start where it belongs. *)
  for member = first to first + size - 1 do
    let dimensions, _ = Array.unsafe_get units member in
    Array.iter (fun d -> set_int starts (d + 2) (int_at starts (d + 2) + 1)) dimensions;
    total := !total + Array.length dimensions
  done;
  for d = 1 to width + 1 do
    set_int starts d (int_at starts d + int_at starts (d - 1))
  done;
  let members = ints !total and weights = floats !total in
  for member = 0 to size - 1 do
    let dimensions, values = Array.unsafe_get units (first + member) in
    for k = 0 to Array.length dimensions - 1 do
      let d = Array.unsafe_get dimensions k + 1 in
      let place = int_at starts d in
      set_int members place member;
      set weights place (Array.unsafe_get values k);
      set_int starts d (place + 1)
    done
  done;
  { starts; members; weights }

(** Calls [visit earlier later] for every pair at least [floor ()] similar, and possibly for some
    just below. The floor may rise meanwhile. *)
let near vectors ~floor visit =
  let count = Array.length vectors in
  let width = Array.fold_left (fun width vector -> max width (Vec.length vector)) 0 vectors in
  let units = Array.map unit_of vectors and dots = floats block_size in
  let start = ref 0 in
  while !start < count do
    let first = !start in
    let size = min block_size (count - first) in
    let { starts; members; weights } = index units ~first ~size ~width in
    for later = first + 1 to count - 1 do
      let dimensions, values = Array.unsafe_get units later in
      clear dots 0.;
      for k = 0 to Array.length dimensions - 1 do
        let d = Array.unsafe_get dimensions k and value = Array.unsafe_get values k in
        for place = int_at starts d to int_at starts (d + 1) - 1 do
          let member = int_at members place in
          set dots member (at dots member +. (value *. at weights place))
        done
      done;
      let limit = floor () -. 1e-6 in
      for member = 0 to min size (later - first) - 1 do
        if at dots member >= limit then visit (first + member) later
      done
    done;
    start := first + size
  done
