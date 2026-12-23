(** Command-line grammar: typed flags and positionals. *)

type kind = String | Number | Integer | Boolean | Any

type argument = {
  name : string;  (** kebab-case for flags, the property name for positionals *)
  key : string;  (** property the value is stored under *)
  short : string option;
  kind : kind;
  shown : string;  (** type label in help *)
  repeated : bool;  (** a repeatable flag, or a variadic positional *)
  description : string;
  enum : string list;
  file : bool;  (** accepts [@path], [@-] and [@@literal] *)
  parse : (string -> Json.t) option;
}

type spec = {
  command : string;
  about : string;
  flags : argument list;
  positionals : argument list;
}

let usage_error message = Opening.refuse 2 message

let kebab name =
  Text.concat ""
    (List.init (Text.length name) (fun index ->
         let letter = Text.sub name index 1 in
         let code = Text.code name index in
         if code >= 65 && code <= 90 then "-" ^ Text.lowercase letter else letter))

(** [--db] style lookahead: such a token is never consumed as a value. *)
let looks_like_flag token =
  Text.length token > 2
  && Text.starts_with token "--"
  &&
  let code = Text.code token 2 lor 32 in
  code >= 97 && code <= 122

let read_file raw name =
  if not (Text.starts_with raw "@") then raw
  else
    let path = Text.sub raw 1 (Text.length raw - 1) in
    if Text.starts_with path "@" then path
    else if path = "" then
      usage_error ("Empty file path for " ^ name ^ "; use @@ for a literal leading @")
    else
      match if path = "-" then Some (Host.read_stdin ()) else Host.read_file path with
      | Some text -> text
      | None ->
          usage_error
            ("Cannot read value file for " ^ name ^ ": " ^ path
           ^ " (use @@ for a literal leading @)")

let kind_name = function
  | String -> "string"
  | Number -> "number"
  | Integer -> "integer"
  | Boolean -> "boolean"
  | Any -> "json"

let convert argument raw =
  let value = if argument.file then read_file raw argument.name else raw in
  match argument.parse with
  | Some parse -> parse value
  | None ->
      let result =
        match argument.kind with
        | String -> Json.text value
        | Number | Integer ->
            let number = Num.of_text value in
            if
              Text.is_blank value
              || (not (Num.is_finite number))
              || (argument.kind = Integer && not (Num.is_integer number))
            then
              usage_error
                ("Expected " ^ kind_name argument.kind ^ " for " ^ argument.name ^ ": " ^ value)
            else Json.number number
        | Boolean -> (
            match value with
            | "true" -> Json.boolean true
            | "false" -> Json.boolean false
            | _ -> usage_error ("Expected boolean for " ^ argument.name))
        | Any -> (
            try Json.parse value
            with _ -> usage_error ("Invalid JSON for " ^ argument.name))
      in
      if not (List.is_empty argument.enum) && not (Json.is_text result && List.mem (Json.to_text result) argument.enum)
      then usage_error (argument.name ^ " must be one of: " ^ Text.concat ", " argument.enum)
      else result

let unknown_flag flag name flags =
  let prefix = Text.sub name 0 (min 3 (Text.length name)) in
  let suggestion =
    if prefix = "" then None else List.find_opt (fun a -> Text.starts_with a.name prefix) flags
  in
  let allowed = Text.concat ", " (List.map (fun a -> "--" ^ a.name) flags) in
  usage_error
    ("Unknown flag: " ^ flag
    ^ (match suggestion with Some a -> "; did you mean --" ^ a.name ^ "?" | None -> "")
    ^ ". Allowed flags: "
    ^ if allowed = "" then "(none)" else allowed)

let split_flag token =
  match Text.index token "=" with
  | Some at -> (Text.sub token 0 at, Some (Text.sub token (at + 1) (Text.length token - at - 1)))
  | None -> (token, None)

let strip prefix text =
  if Text.starts_with text prefix then
    Text.sub text (Text.length prefix) (Text.length text - Text.length prefix)
  else text

let bare_name flag =
  strip "no-" (if Text.starts_with flag "--" then strip "--" flag else strip "-" flag)

(** Parsed values in first-assignment order, keyed by property. *)
let parse argv spec =
  let values = ref [] in
  let set key value =
    values :=
      if List.mem_assoc key !values then
        List.map (fun (k, v) -> (k, if k = key then value else v)) !values
      else !values @ [ (key, value) ]
  in
  let assign argument raw =
    let value = convert argument raw in
    if argument.repeated then
      let prior =
        match List.assoc_opt argument.key !values with Some list -> Json.items list | None -> []
      in
      set argument.key (Json.list Fun.id (prior @ [ value ]))
    else set argument.key value
  in
  let rec scan positions = function
    | [] -> List.rev positions
    | "--" :: rest -> List.rev_append positions rest
    | token :: rest when token = "-" || not (Text.starts_with token "-") ->
        scan (token :: positions) rest
    | token :: rest -> (
        let flag, inline = split_flag token in
        let negative = Text.starts_with flag "--no-" in
        let name = bare_name flag in
        match
          List.find_opt (fun a -> a.name = name || a.key = name || a.short = Some name) spec.flags
        with
        | None -> unknown_flag flag name spec.flags
        | Some argument -> (
            if negative && argument.kind <> Boolean then
              usage_error ("--no-" ^ argument.name ^ " requires a boolean flag");
            match (inline, rest) with
            | Some raw, _ ->
                assign argument raw;
                scan positions rest
            | None, _ when argument.kind = Boolean ->
                assign argument (if negative then "false" else "true");
                scan positions rest
            | None, next :: rest when not (looks_like_flag next) ->
                assign argument next;
                scan positions rest
            | None, _ -> usage_error ("Missing value: --" ^ argument.name)))
  in
  let rec place positions = function
    | _ when List.is_empty positions -> ()
    | [] -> usage_error ("Unexpected positional: " ^ List.hd positions)
    | argument :: _ when argument.repeated ->
        set argument.key (Json.list (convert argument) positions)
    | argument :: rest ->
        set argument.key (convert argument (List.hd positions));
        place (List.tl positions) rest
  in
  place (scan [] argv) spec.positionals;
  !values

let help spec =
  let describe a =
    a.shown
    ^ (if List.is_empty a.enum then "" else " (" ^ Text.concat "|" a.enum ^ ")")
    ^ (if a.file then " (@file, @- stdin, @@ literal @)" else "")
    ^ "  " ^ a.description
  in
  let positional a = "<" ^ a.name ^ (if a.repeated then "..." else "") ^ ">" in
  let flag a =
    "  --" ^ a.name
    ^ (match a.short with Some short -> ", -" ^ short | None -> "")
    ^ "  " ^ describe a
  in
  "Usage: " ^ spec.command ^ " "
  ^ Text.concat " " (List.map positional spec.positionals)
  ^ " [flags]\n" ^ spec.about ^ "\n\nPositionals:\n"
  ^ Text.concat "\n" (List.map (fun a -> "  " ^ a.name ^ "  " ^ describe a) spec.positionals)
  ^ "\nFlags:\n"
  ^ Text.concat "\n" (List.map flag spec.flags)
  ^ "\n"
