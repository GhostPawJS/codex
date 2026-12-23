(** The JSON Schema subset spoken by every tool: construction, printing and validation. *)

type t = {
  types : string list option;  (** like {!enum} and {!one_of}, an empty list allows nothing *)
  description : string option;
  properties : (string * t) list;
  required : string list;
  enum : Json.t list option;
  items : t option;
  one_of : t list option;
  json : Json.t;  (** the schema exactly as published *)
}

let any =
  {
    types = None;
    description = None;
    properties = [];
    required = [];
    enum = None;
    items = None;
    one_of = None;
    json = Json.record [];
  }

let scalar kind description =
  {
    any with
    types = Some [ kind ];
    description = Some description;
    json = Json.record [ ("type", Json.text kind); ("description", Json.text description) ];
  }

let string = scalar "string"
let number = scalar "number"
let integer = scalar "integer"
let boolean = scalar "boolean"

let enum values description =
  let values = List.map Json.text values in
  {
    (string description) with
    enum = Some values;
    json =
      Json.record
        [
          ("type", Json.text "string");
          ("enum", Json.list Fun.id values);
          ("description", Json.text description);
        ];
  }

let array items description =
  {
    any with
    types = Some [ "array" ];
    description = Some description;
    items = Some items;
    json =
      Json.record
        [
          ("type", Json.text "array");
          ("items", items.json);
          ("description", Json.text description);
        ];
  }

let object_ properties ~required description =
  {
    any with
    types = Some [ "object" ];
    description = Some description;
    properties;
    required;
    json =
      Json.record
        [
          ("type", Json.text "object");
          ("properties", Json.record (List.map (fun (name, schema) -> (name, schema.json)) properties));
          ("required", Json.list Json.text required);
          ("description", Json.text description);
        ];
  }

(** Reads a schema supplied by a caller of the generic MCP server. *)
let rec of_json json =
  let field name = Json.get json name in
  let list name = Json.items (field name) in
  let given name = if Json.is_truthy (field name) then Some (list name) else None in
  let kind = field "type" in
  {
    types =
      (if Json.is_text kind && Json.to_text kind <> "" then Some [ Json.to_text kind ]
       else Option.map (List.map Json.to_text) (given "type"));
    description = (if Json.is_text (field "description") then Some (Json.to_text (field "description")) else None);
    properties = List.map (fun (name, value) -> (name, of_json value)) (Json.fields (field "properties"));
    required = List.map Json.to_text (list "required");
    enum = given "enum";
    items = (if Json.is_object (field "items") then Some (of_json (field "items")) else None);
    one_of = Option.map (List.map of_json) (given "oneOf");
    json;
  }

let kinds schema = Option.value schema.types ~default:[]
let choices schema = Option.value schema.enum ~default:[]
let kind_name schema = match kinds schema with kind :: _ -> kind | [] -> ""

let matches input = function
  | "object" -> Json.is_object input
  | "array" -> Json.is_array input
  | "integer" -> Json.is_number input && Num.is_integer (Json.to_number input)
  | "number" -> Json.is_number input && Num.is_finite (Json.to_number input)
  | "null" -> Json.is_null input
  | "string" -> Json.is_text input
  | "boolean" -> Json.is_boolean input
  | _ -> false

(** Problems in document order; the empty list means valid. *)
let rec validate ?(path = "$") schema input =
  let fails holds = function None -> false | Some choices -> not (List.exists holds choices) in
  if fails (matches input) schema.types then
    [ path ^ ": expected " ^ Text.concat "," (kinds schema) ]
  else
    let enum =
      let printed = lazy (Json.print input) in
      if fails (fun value -> Json.print value = Lazy.force printed) schema.enum then
        [ path ^ ": expected one of " ^ Json.print (Json.list Fun.id (choices schema)) ]
      else []
    in
    let branches =
      if fails (fun branch -> List.is_empty (validate ~path branch input)) schema.one_of then
        [ path ^ ": must match at least one schema branch" ]
      else []
    in
    let nested =
      if Json.is_object input then
        List.filter_map
          (fun name ->
            if Json.has input name then None else Some (path ^ "." ^ name ^ ": required"))
          schema.required
        @ Slice.concat_map
            (fun (name, property) ->
              if Json.has input name then
                validate ~path:(path ^ "." ^ name) property (Json.get input name)
              else [])
            schema.properties
      else
        match schema.items with
        | Some items when Json.is_array input ->
            List.mapi (fun index value -> (index, value)) (Json.items input)
            |> Slice.concat_map (fun (index, value) ->
                   validate ~path:(path ^ "[" ^ string_of_int index ^ "]") items value)
        | _ -> []
    in
    enum @ branches @ nested
