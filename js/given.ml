(** Optional arguments as JavaScript callers pass them: absent, [undefined] or [null]. *)

let now options = Option.value (Codec.number_field options "now") ~default:(Clock.now ())
let time value = if Json.is_nullish value then Clock.now () else Json.to_number value
let provenance options = Codec.text_field options "provenance"

(** [value ?? fallback] for a default parameter, which only [undefined] triggers. *)
let default fallback value = if Json.is_undefined value then fallback else value

let nullable encode = function Some value -> encode value | None -> Json.null
