(** The JSON Schema subset spoken by every tool: construction, printing and validation. *)

type t = {
  types : string list;
  description : string option;
  properties : (string * t) list;
  required : string list;
  enum : Json.t list;
  items : t option;
  one_of : t list;
  json : Json.t;  (** the schema exactly as published *)
}

let any =
  {
    types = [];
    description = None;
    properties = [];
    required = [];
    enum = [];
    items = None;
    one_of = [];
    json = Json.record [];
  }

let scalar kind description =
  {
    any with
    types = [ kind ];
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
    enum = values;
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
    types = [ "array" ];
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
    types = [ "object" ];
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
  let kind = field "type" in
  {
    types =
      (if Json.is_text kind then [ Json.to_text kind ] else List.map Json.to_text (Json.items kind));
    description = (if Json.is_text (field "description") then Some (Json.to_text (field "description")) else None);
    properties = List.map (fun (name, value) -> (name, of_json value)) (Json.fields (field "properties"));
    required = List.map Json.to_text (list "required");
    enum = list "enum";
    items = (if Json.is_object (field "items") then Some (of_json (field "items")) else None);
    one_of = List.map of_json (list "oneOf");
    json;
  }

let kind_name schema = match schema.types with kind :: _ -> kind | [] -> ""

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
  if not (List.is_empty schema.types) && not (List.exists (matches input) schema.types) then
    [ path ^ ": expected " ^ Text.concat "," schema.types ]
  else
    let enum =
      if List.is_empty schema.enum then []
      else
        let printed = Json.print input in
        if List.exists (fun value -> Json.print value = printed) schema.enum then []
        else [ path ^ ": expected one of " ^ Json.print (Json.list Fun.id schema.enum) ]
    in
    let branches =
      if not (List.is_empty schema.one_of) && not (List.exists (fun s -> List.is_empty (validate ~path s input)) schema.one_of)
      then [ path ^ ": must match at least one schema branch" ]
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
