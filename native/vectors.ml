(** Many vectors in memory: what each occupies, which is little, one after another. *)

type t = {
  mutable positions : Bytes.t;
  mutable weights : Bytes.t;
  mutable count : int;
  ends : int Column.t;  (** where the entries of each vector end, and those of the next start *)
}

let create () =
  { positions = Bytes.empty; weights = Bytes.empty; count = 0; ends = Column.create () }

(** Writes what the [size] numbers [at] a place occupy behind [count] entries; answers the new count. *)
external append :
  Bytes.t -> Bytes.t -> (int[@untagged]) -> Vec.t -> (int[@untagged]) -> (int[@untagged]) -> (int[@untagged])
  = "codex_no_bytecode" "codex_vectors_append"
[@@noalloc]

external norm2 : Bytes.t -> (int[@untagged]) -> (int[@untagged]) -> (float[@unboxed])
  = "codex_no_bytecode" "codex_vectors_norm2"
[@@noalloc]

external sum :
  Bytes.t -> Bytes.t -> (int[@untagged]) -> (int[@untagged]) -> Vec.t -> (float[@unboxed])
  = "codex_no_bytecode" "codex_vectors_dot"
[@@noalloc]

let grow t =
  let more = 4096 + Bytes.length t.positions in
  t.positions <- Bytes.extend t.positions 0 more;
  t.weights <- Bytes.extend t.weights 0 (4 * more)

(** Adds the vector that starts [~at] a place, under the next number; answers its squared length. *)
let add t vector ~at =
  if t.count + Embedding.dimension > Bytes.length t.positions then grow t;
  let first = t.count in
  t.count <- append t.positions t.weights first vector at Embedding.dimension;
  Column.add t.ends t.count;
  norm2 t.weights first t.count

(** Prepares a search: the dot product of [vector] with the one of a number. *)
let dot { positions; weights; ends; _ } vector slot =
  let first = if slot = 0 then 0 else Column.get ends (slot - 1) in
  sum positions weights first (Column.get ends slot) vector
