(** Embeddings as typed arrays. *)

type t

external length : t -> int = "length" [@@mel.get]
external of_array : float array -> t = "Float32Array" [@@mel.new]
external get : t -> int -> float = "" [@@mel.get_index]
external set : t -> int -> float -> unit = "" [@@mel.set_index]

let norm2 vector =
  let sum = ref 0. in
  for index = 0 to length vector - 1 do
    let value = get vector index in
    sum := !sum +. (value *. value)
  done;
  !sum

(** Rounds to single precision, then scales to unit length. *)
let unit_of buckets =
  let vector = of_array buckets in
  let norm = norm2 vector in
  if norm <> 0. then (
    let scale = 1. /. sqrt norm in
    for index = 0 to length vector - 1 do
      set vector index (get vector index *. scale)
    done);
  vector

(** Calls [visit] with every occupied position and its value, in order. *)
let iter_nonzero vector visit =
  for index = 0 to length vector - 1 do
    let value = get vector index in
    if value <> 0. then visit index value
  done

(** Occupied positions and their values. *)
let nonzero vector =
  let positions = ref [] in
  for index = length vector - 1 downto 0 do
    if get vector index <> 0. then positions := index :: !positions
  done;
  let positions = Array.of_list !positions in
  (positions, Array.map (get vector) positions)

(** Cosine similarity; zero for empty, mismatched or zero vectors. *)
let similarity a b =
  let size = length a in
  if size = 0 || size <> length b then 0.
  else
    let dot = ref 0. and norm_a = ref 0. and norm_b = ref 0. in
    for index = 0 to size - 1 do
      let x = get a index and y = get b index in
      dot := !dot +. (x *. y);
      norm_a := !norm_a +. (x *. x);
      norm_b := !norm_b +. (y *. y)
    done;
    if !norm_a = 0. || !norm_b = 0. then 0. else !dot /. sqrt (!norm_a *. !norm_b)

type bytes

(** A view when alignment allows, else a copy; [None] for anything but a non-empty blob. *)
let of_blob : 'a -> t option =
  [%mel.raw
    {|value => {
	const bytes = value instanceof Uint8Array ? value
		: ArrayBuffer.isView(value) ? new Uint8Array(value.buffer, value.byteOffset, value.byteLength)
		: value instanceof ArrayBuffer ? new Uint8Array(value) : undefined;
	if (bytes === undefined || bytes.byteLength === 0) return undefined;
	const aligned = bytes.byteOffset % 4 === 0 ? bytes : bytes.slice();
	return new Float32Array(aligned.buffer, aligned.byteOffset, bytes.byteLength >>> 2);
}|}]

let to_blob : t -> bytes =
  [%mel.raw "vector => new Uint8Array(vector.buffer, vector.byteOffset, vector.byteLength)"]
