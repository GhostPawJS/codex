(** JSON values are plain JavaScript values. *)

type t

let null : t = [%mel.raw "null"]
let undefined : t = [%mel.raw "undefined"]

external boolean : bool -> t = "%identity"
external number : float -> t = "%identity"
external int : int -> t = "%identity"
external text : string -> t = "%identity"
external of_array : t array -> t = "%identity"
external to_text : t -> string = "%identity"
external to_number : t -> float = "%identity"
external to_int : t -> int = "%identity"
external to_array : t -> t array = "%identity"
external parse : string -> t = "parse" [@@mel.scope "JSON"]
external indented : t -> t -> int -> string = "stringify" [@@mel.scope "JSON"]
external display : t -> string = "String"
external is_array : t -> bool = "isArray" [@@mel.scope "Array"]
external get_field : t -> string -> t = "" [@@mel.get_index]
external has_own : t -> string -> bool = "hasOwn" [@@mel.scope "Object"]
external entries : t -> (string * t) array = "entries" [@@mel.scope "Object"]


(** What has no JSON form, such as a function, is null. *)
let print : t -> string = [%mel.raw "value => JSON.stringify(value) ?? 'null'"]

let print_pretty value = indented value null 2
let list encode values = of_array (Array.of_list (List.map encode values))

(* Defining, not assigning, keeps a "__proto__" key an ordinary field. *)
let set_own : t -> string -> t -> unit =
  [%mel.raw
    {|(record, name, value) => {
	if (name === '__proto__') Object.defineProperty(record, name, { value, writable: true, enumerable: true, configurable: true });
	else record[name] = value;
}|}]

let record fields =
  let record : t = [%mel.raw "{}"] in
  let rec add = function
    | [] -> record
    | (name, value) :: rest ->
        set_own record name value;
        add rest
  in
  add fields

(* {1 Inspection} *)

let is_undefined value = Js.typeof value = "undefined"
let is_null value = value == null
let is_nullish value = is_undefined value || is_null value
let is_text value = Js.typeof value = "string"
let is_number value = Js.typeof value = "number"
let is_boolean value = Js.typeof value = "boolean"
let is_container value = Js.typeof value = "object" && not (is_null value)
let is_object value = is_container value && not (is_array value)
let is_true value = value == boolean true
let is_truthy : t -> bool = [%mel.raw "value => Boolean(value)"]
let items value = if is_array value then Array.to_list (to_array value) else []
let fields value = if is_container value then Array.to_list (entries value) else []
let get value name = if is_nullish value then undefined else get_field value name
let has value name = is_container value && has_own value name

(** Sets a field like an object spread does: an existing key keeps its place. *)
let assign fields name value =
  if List.mem_assoc name fields then
    List.map (fun (key, old) -> (key, if key = name then value else old)) fields
  else fields @ [ (name, value) ]
