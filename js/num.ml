(** JavaScript numbers. *)

external exp : float -> float = "exp" [@@mel.scope "Math"]
external log : float -> float = "log" [@@mel.scope "Math"]
external min : float -> float -> float = "min" [@@mel.scope "Math"]
external max : float -> float -> float = "max" [@@mel.scope "Math"]
external round : float -> float = "round" [@@mel.scope "Math"]
external pow : float -> int -> float = "pow" [@@mel.scope "Math"]
external is_finite : float -> bool = "isFinite" [@@mel.scope "Number"]
external is_integer : float -> bool = "isInteger" [@@mel.scope "Number"]
external to_string : float -> string = "String"
external of_text : string -> float = "Number"
external fixed : float -> int -> string = "toFixed" [@@mel.send]
external unfused : float -> float = "%identity"

external show : int -> string = "String"

(** The sum of two whole numbers beyond the 32 bits of [+]. *)
let plus : int -> int -> int = [%mel.raw "(a, b) => a + b"]

let nan : float = [%mel.raw "NaN"]
let pow2 exponent = pow 2. exponent
let fixed2 value = fixed value 2
