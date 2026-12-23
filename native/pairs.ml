(** Finds similar pairs among many embeddings.

    Vectors are laid out in blocks, one column per dimension, that stay in the cache while every
    later vector is compared with the whole block at once in single precision. *)

let block_size = 512

external fill : Vec.t array -> int -> int -> int -> Bytes.t -> unit = "codex_pairs_fill" [@@noalloc]

(** Members of the block, up to a count, that may reach the floor with a vector; returns how many. *)
external scan : Bytes.t -> int -> Vec.t -> (float[@unboxed]) -> Bytes.t -> int
  = "codex_pairs_scan_byte" "codex_pairs_scan"
[@@noalloc]

(** Calls [visit earlier later] for every pair at least [floor ()] similar, and possibly for some
    just below. The floor may rise meanwhile. *)
let near vectors ~floor visit =
  let count = Array.length vectors in
  let width = Array.fold_left (fun width vector -> max width (Vec.length vector)) 0 vectors in
  let block = Bytes.create (4 * width * block_size) and found = Bytes.create (4 * block_size) in
  let start = ref 0 in
  while !start < count do
    let first = !start in
    let size = min block_size (count - first) in
    fill vectors first size width block;
    for later = first + 1 to count - 1 do
      let hits = scan block (min size (later - first)) vectors.(later) (floor ()) found in
      for hit = 0 to hits - 1 do
        visit (first + Int32.to_int (Bytes.get_int32_ne found (4 * hit))) later
      done
    done;
    start := first + size
  done
