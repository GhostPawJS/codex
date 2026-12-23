(** Many vectors in memory. At first each stays where it was read, in one block with others, which
    costs nothing. If searches go on, they are {!Filed}: that is smaller and quicker to search. *)

type blocks = { blocks : Vec.t Column.t; places : int Column.t  (** where each vector starts *) }
type form = Blocks of blocks | Filed of Filed.t
type t = { mutable form : form; mutable searches : int }

let create () =
  { form = Blocks { blocks = Column.create (); places = Column.create () }; searches = 0 }

(** Adds the vector that starts [~at] a place, under the next number; answers its squared length. *)
let add t vector ~at =
  (match t.form with
  | Filed filed -> Filed.add filed vector ~at
  | Blocks { blocks; places } ->
      Column.add blocks vector;
      Column.add places at);
  let norm = ref 0. in
  for index = at to at + Embedding.dimension - 1 do
    let value = Vec.get vector index in
    norm := !norm +. (value *. value)
  done;
  !norm

(* Filing takes as long as some searches do. A smaller number of blocks fits the processor's cache and
   is quick enough. *)
let is_worth_filing t { blocks; _ } = t.searches >= 16 && Column.length blocks > 4096

let file { blocks; places } =
  let filed = Filed.create () in
  for slot = 0 to Column.length blocks - 1 do
    Filed.add filed (Column.get blocks slot) ~at:(Column.get places slot)
  done;
  filed

type positions

external positions : int array -> positions = "from" [@@mel.scope "Int32Array"]
external count : positions -> int = "length" [@@mel.get]
external position : positions -> int -> int = "" [@@mel.get_index]

let occupied vector =
  let occupied = Column.create () in
  for index = 0 to Vec.length vector - 1 do
    if Vec.get vector index <> 0. then Column.add occupied index
  done;
  positions occupied

let dot_block vector positions block place =
  let sum = ref 0. in
  for at = 0 to count positions - 1 do
    let index = position positions at in
    sum := !sum +. (Vec.get vector index *. Vec.get block (place + index))
  done;
  !sum

(** Prepares a search: the dot product of [vector] with the one of a number. *)
let dot t vector =
  t.searches <- t.searches + 1;
  match t.form with
  | Blocks ({ blocks; places } as all) when not (is_worth_filing t all) ->
      let positions = occupied vector in
      fun slot -> dot_block vector positions (Column.get blocks slot) (Column.get places slot)
  | form ->
      let filed = match form with Filed filed -> filed | Blocks blocks -> file blocks in
      t.form <- Filed filed;
      Filed.dot filed vector
