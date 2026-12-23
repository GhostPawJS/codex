(** Hash table that remembers insertion order: a JavaScript [Map]. *)

type ('k, 'v) t

external create : unit -> ('k, 'v) t = "Map" [@@mel.new]
external find : ('k, 'v) t -> 'k -> 'v option = "get" [@@mel.send] [@@mel.return undefined_to_opt]
external mem : ('k, 'v) t -> 'k -> bool = "has" [@@mel.send]
external set : ('k, 'v) t -> 'k -> 'v -> unit = "set" [@@mel.send]
external size : ('k, 'v) t -> int = "size" [@@mel.get]
external key_iterator : ('k, 'v) t -> 'k Js.Iterator.t = "keys" [@@mel.send]
external to_array : 'k Js.Iterator.t -> 'k array = "from" [@@mel.scope "Array"]

let keys table = Array.to_list (to_array (key_iterator table))
