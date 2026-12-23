(** Embeddings, kept in their stored form: packed little-endian 32-bit floats. *)

type t = string

(** Rounds to single precision, then scales to unit length. *)
external unit_of : float array -> t = "codex_vec_unit"

(** Cosine similarity; zero for empty, mismatched or zero vectors. *)
external similarity : t -> t -> (float[@unboxed]) = "codex_no_bytecode" "codex_vec_similarity"
[@@noalloc]

let length vector = String.length vector / 4
let get vector index = Int32.float_of_bits (String.get_int32_le vector (4 * index))

(** Calls [visit] with every occupied position and its value, in order. *)
let iter_nonzero vector visit =
  for index = 0 to length vector - 1 do
    let bits = String.get_int32_le vector (4 * index) in
    if not (Int32.equal bits 0l) then visit index (Int32.float_of_bits bits)
  done

let norm2 vector =
  let sum = ref 0. in
  for index = 0 to (String.length vector / 4) - 1 do
    let value = get vector index in
    sum := !sum +. (value *. value)
  done;
  !sum
