(** Growing arrays. *)

type 'a t = 'a Dynarray.t

let create = Dynarray.create
let length = Dynarray.length
let add = Dynarray.add_last
let get = Dynarray.get
let set = Dynarray.set
