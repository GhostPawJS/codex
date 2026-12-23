(** Embeddings, kept in their stored form: packed little-endian 32-bit floats. *)

type t = string

(** Rounds to single precision, then scales to unit length. *)
external unit_of : float array -> t = "codex_vec_unit"

(** Cosine similarity; zero for empty, mismatched or zero vectors. *)
external similarity : t -> t -> (float[@unboxed]) = "codex_vec_similarity_byte" "codex_vec_similarity"
[@@noalloc]

let length vector = String.length vector / 4
let get vector index = Int32.float_of_bits (String.get_int32_le vector (4 * index))

(** Occupied positions and their values. *)
let nonzero vector =
  let occupied = ref [] in
  for index = (String.length vector / 4) - 1 downto 0 do
    let value = get vector index in
    if value <> 0. then occupied := (index, value) :: !occupied
  done;
  let occupied = Array.of_list !occupied in
  (Array.map fst occupied, Array.map snd occupied)

let norm2 vector =
  let sum = ref 0. in
  for index = 0 to (String.length vector / 4) - 1 do
    let value = get vector index in
    sum := !sum +. (value *. value)
  done;
  !sum
