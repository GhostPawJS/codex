(** Growing arrays: JavaScript's own. *)

type 'a t = 'a array

let create () : 'a t = [||]

external length : 'a t -> int = "length" [@@mel.get]
external add : 'a t -> 'a -> unit = "push" [@@mel.send]

let get = Array.unsafe_get
let set = Array.unsafe_set
