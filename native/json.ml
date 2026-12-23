(** JSON values with the observable behaviour of JavaScript's [JSON]. *)

type t =
  | Undefined  (** kept as a field, skipped when printed *)
  | Null
  | Boolean of bool
  | Number of float
  | Text of string
  | List of t list
  | Record of (string * t) list

let undefined = Undefined
let null = Null
let boolean value = Boolean value
let number value = Number value
let int value = Number (float_of_int value)
let text value = Text value
let list encode values = List (List.map encode values)
let record fields = Record fields

(* {1 Inspection} *)

let is_undefined value = value = Undefined
let is_null value = value = Null
let is_nullish = function Undefined | Null -> true | _ -> false
let is_text = function Text _ -> true | _ -> false
let is_number = function Number _ -> true | _ -> false
let is_boolean = function Boolean _ -> true | _ -> false
let is_array = function List _ -> true | _ -> false
let is_object = function Record _ -> true | _ -> false
let is_container = function List _ | Record _ -> true | _ -> false
let is_true value = value = Boolean true

let is_truthy = function
  | Undefined | Null | Boolean false | Text "" -> false
  | Number value -> value <> 0. && value = value
  | _ -> true

let to_text = function Text value -> value | _ -> ""
let to_number = function Number value -> value | _ -> Float.nan

(* Converting a number that no [int] can hold gives something else on every processor. *)
let to_int = function
  | Number value ->
      if value >= 4e18 then max_int else if value <= -4e18 then min_int else int_of_float value
  | _ -> 0

let items = function List values -> values | _ -> []
let fields = function Record fields -> fields | _ -> []

let get value name =
  match value with
  | Record fields -> Option.value (List.assoc_opt name fields) ~default:Undefined
  | _ -> Undefined

let has value name = match value with Record fields -> List.mem_assoc name fields | _ -> false

(** Sets a field like an object spread does: an existing key keeps its place. *)
let assign fields name value =
  if List.mem_assoc name fields then
    List.map (fun (key, old) -> (key, if key = name then value else old)) fields
  else fields @ [ (name, value) ]

(* {1 Printing} *)

let quote buffer text =
  let size = String.length text in
  let flush from at = if at > from then Buffer.add_substring buffer text from (at - from) in
  let escape = function
    | '"' -> "\\\""
    | '\\' -> "\\\\"
    | '\n' -> "\\n"
    | '\r' -> "\\r"
    | '\t' -> "\\t"
    | '\b' -> "\\b"
    | '\012' -> "\\f"
    | c -> Printf.sprintf "\\u%04x" (Char.code c)
  in
  let rec go from at =
    if at >= size then flush from at
    else
      match String.unsafe_get text at with
      | ('"' | '\\' | '\000' .. '\031') as c ->
          flush from at;
          Buffer.add_string buffer (escape c);
          go (at + 1) (at + 1)
      | '\xed' when at + 2 < size && text.[at + 1] >= '\xa0' ->
          flush from at;
          Printf.bprintf buffer "\\u%04x" (fst (Unicode.decode text at));
          go (at + 3) (at + 3)
      | _ -> go from (at + 1)
  in
  Buffer.add_char buffer '"';
  go 0 0;
  Buffer.add_char buffer '"'

let write ~pretty buffer value =
  let break depth =
    if pretty then (
      Buffer.add_char buffer '\n';
      for _ = 1 to depth do
        Buffer.add_string buffer "  "
      done)
  in
  let sequence opening closing depth write_item = function
    | [] ->
        Buffer.add_char buffer opening;
        Buffer.add_char buffer closing
    | items ->
        Buffer.add_char buffer opening;
        List.iteri
          (fun index item ->
            if index > 0 then Buffer.add_char buffer ',';
            break (depth + 1);
            write_item item)
          items;
        break depth;
        Buffer.add_char buffer closing
  in
  let rec go depth = function
    | Undefined | Null -> Buffer.add_string buffer "null"
    | Boolean value -> Buffer.add_string buffer (if value then "true" else "false")
    | Number value ->
        Buffer.add_string buffer (if Num.is_finite value then Num.to_string value else "null")
    | Text value -> quote buffer value
    | List values -> sequence '[' ']' depth (go (depth + 1)) values
    | Record fields ->
        let field (name, value) =
          quote buffer name;
          Buffer.add_string buffer (if pretty then ": " else ":");
          go (depth + 1) value
        in
        let present =
          if List.exists (fun (_, value) -> value = Undefined) fields then
            List.filter (fun (_, value) -> value <> Undefined) fields
          else fields
        in
        sequence '{' '}' depth field present
  in
  go 0 value

let to_string ~pretty value =
  let buffer = Buffer.create 1024 in
  write ~pretty buffer value;
  Buffer.contents buffer

let print value = to_string ~pretty:false value
let print_pretty value = to_string ~pretty:true value

(** JavaScript's [String(value)]. *)
let rec display = function
  | Undefined -> "undefined"
  | Null -> "null"
  | Boolean value -> string_of_bool value
  | Number value -> Num.to_string value
  | Text value -> value
  | List values ->
      String.concat ","
        (List.map (function Undefined | Null -> "" | value -> display value) values)
  | Record _ -> "[object Object]"

(* {1 Parsing} *)

exception Syntax of int * string

(* V8 explains a surprising character by quoting its surroundings, in UTF-16 units. *)
let unexpected text at =
  let special = List.mem text [ "NaN"; "Infinity"; "undefined"; "[object Object]" ] in
  if special then "\"" ^ text ^ "\" is not valid JSON"
  else if at >= String.length text then "Unexpected end of JSON input"
  else
    let units = Text.units text in
    let position = Array.length (Text.units (String.sub text 0 at)) in
    let size = Array.length units in
    let slice from upto =
      let buffer = Buffer.create 32 in
      let rec go index =
        if index < upto then
          let unit = units.(index) in
          if unit land 0xfc00 = 0xd800 && index + 1 < upto && units.(index + 1) land 0xfc00 = 0xdc00 then (
            Unicode.add buffer (0x10000 + ((unit land 0x3ff) lsl 10) + (units.(index + 1) land 0x3ff));
            go (index + 2))
          else (
            Unicode.add buffer unit;
            go (index + 1))
      in
      go from;
      Buffer.contents buffer
    in
    let context =
      if size < 21 then "\"" ^ text ^ "\""
      else if position < 10 then "\"" ^ slice 0 (position + 10) ^ "\"..."
      else if position < size - 10 then "...\"" ^ slice (position - 10) (position + 10) ^ "\"..."
      else "...\"" ^ slice (position - 10) size ^ "\""
    in
    "Unexpected token '" ^ slice position (position + 1) ^ "', " ^ context ^ " is not valid JSON"

let located text at message =
  let column = ref 1 and line = ref 1 and position = ref 0 in
  let previous = ref 0 in
  ignore
    (Unicode.fold
       (fun () code ->
         let width = if code < 0x10000 then 1 else 2 in
         position := !position + width;
         if code = 10 && !previous = 13 then ()
         else if code = 10 || code = 13 then (
           incr line;
           column := 1)
         else column := !column + width;
         previous := code)
       () (String.sub text 0 at));
  Printf.sprintf "%s in JSON at position %d (line %d column %d)" message !position !line !column

(* Objects list integer keys first in ascending order; a repeated key keeps its first place. *)
let normalize_fields reversed =
  let rec has_duplicate = function
    | [] -> false
    | (key, _) :: rest -> List.mem_assoc key rest || has_duplicate rest
  in
  let index key =
    let size = String.length key in
    if size = 0 || size > 10 || (size > 1 && key.[0] = '0') || not (Text.is_digits key) then None
    else match int_of_string key with n when n < 4294967295 -> Some n | _ -> None
  in
  let fields = List.rev reversed in
  let fields =
    if List.compare_length_with fields 24 > 0 then (
      let table = Tbl.create () in
      List.iter (fun (key, value) -> Tbl.set table key value) fields;
      if Tbl.size table = List.length fields then fields
      else List.map (fun key -> (key, Option.get (Tbl.find table key))) (Tbl.keys table))
    else if has_duplicate fields then
      List.fold_left (fun fields (key, value) -> assign fields key value) [] fields
    else fields
  in
  if List.exists (fun (key, _) -> index key <> None) fields then
    let numbered, named = List.partition (fun (key, _) -> index key <> None) fields in
    List.stable_sort (fun (a, _) (b, _) -> compare (index a) (index b)) numbered @ named
  else fields

let parse text =
  let size = String.length text in
  let fail at message = raise (Syntax (at, message)) in
  let peek at = if at < size then String.unsafe_get text at else '\000' in
  let rec skip at =
    if at < size then
      match String.unsafe_get text at with ' ' | '\n' | '\r' | '\t' -> skip (at + 1) | _ -> at
    else at
  in
  (* Numbers and strings in a wrong place have their own wording. *)
  let surprise at =
    let special = List.mem text [ "NaN"; "Infinity"; "undefined"; "[object Object]" ] in
    match peek at with
    | '0' .. '9' | '-' when not special -> fail at "Unexpected number"
    | '"' when not special -> fail at "Unexpected string"
    | _ -> fail at ""
  in
  let hex at =
    let digit index =
      match peek index with
      | '0' .. '9' as c -> Char.code c - 48
      | 'a' .. 'f' as c -> Char.code c - 87
      | 'A' .. 'F' as c -> Char.code c - 55
      | _ -> if index >= size then fail size "Unterminated string" else fail index "Bad Unicode escape"
    in
    let a = digit at in
    let b = digit (at + 1) in
    let c = digit (at + 2) in
    let d = digit (at + 3) in
    (a lsl 12) lor (b lsl 8) lor (c lsl 4) lor d
  in
  let string start =
    let rec plain at =
      if at >= size then fail size "Unterminated string"
      else
        match String.unsafe_get text at with
        | '"' -> (String.sub text start (at - start), at + 1)
        | '\\' ->
            let buffer = Buffer.create (2 * (at - start + 16)) in
            Buffer.add_substring buffer text start (at - start);
            escaped buffer at
        | '\000' .. '\031' -> fail at "Bad control character in string literal"
        | _ -> plain (at + 1)
    and escaped buffer at =
      if at >= size then fail size "Unterminated string"
      else
        match String.unsafe_get text at with
        | '"' -> (Buffer.contents buffer, at + 1)
        | '\000' .. '\031' -> fail at "Bad control character in string literal"
        | '\\' -> (
            let simple c =
              Buffer.add_char buffer c;
              escaped buffer (at + 2)
            in
            if at + 1 >= size then fail size ""
            else
              match text.[at + 1] with
              | ('"' | '\\' | '/') as c -> simple c
              | 'b' -> simple '\b'
              | 'f' -> simple '\012'
              | 'n' -> simple '\n'
              | 'r' -> simple '\r'
              | 't' -> simple '\t'
              | 'u' ->
                  let unit = hex (at + 2) in
                  if
                    unit land 0xfc00 = 0xd800
                    && peek (at + 6) = '\\'
                    && peek (at + 7) = 'u'
                    && match hex (at + 8) with low -> low land 0xfc00 = 0xdc00 | exception Syntax _ -> false
                  then (
                    let low = hex (at + 8) in
                    Unicode.add buffer (0x10000 + ((unit land 0x3ff) lsl 10) + (low land 0x3ff));
                    escaped buffer (at + 12))
                  else (
                    Unicode.add buffer unit;
                    escaped buffer (at + 6))
              | _ when fst (Unicode.decode text (at + 1)) > 0xff -> fail (at + 1) ""
              | _ -> fail (at + 1) "Bad escaped character")
        | c ->
            Buffer.add_char buffer c;
            escaped buffer (at + 1)
    in
    plain start
  in
  let number start =
    let is_digit at = match peek at with '0' .. '9' -> at < size | _ -> false in
    let rec digits at = if is_digit at then digits (at + 1) else at in
    let first = if peek start = '-' then start + 1 else start in
    if not (is_digit first) then
      fail first "No number after minus sign"
    else
      let whole = if peek first = '0' then first + 1 else digits first in
      if peek first = '0' && is_digit whole then raise (Syntax (whole, "Unexpected number"));
      let fraction =
        if whole < size && text.[whole] = '.' then
          if is_digit (whole + 1) then digits (whole + 1)
          else fail (whole + 1) "Unterminated fractional number"
        else whole
      in
      let finish =
        match peek fraction with
        | 'e' | 'E' ->
            let sign = match peek (fraction + 1) with '+' | '-' -> fraction + 2 | _ -> fraction + 1 in
            if is_digit sign then digits sign else fail sign "Exponent part is missing a number"
        | _ -> fraction
      in
      let value =
        if finish = whole && whole - start < 16 && peek start <> '-' then (
          let value = ref 0 in
          for index = start to finish - 1 do
            value := (10 * !value) + Char.code text.[index] - 48
          done;
          float_of_int !value)
        else float_of_string (String.sub text start (finish - start))
      in
      (Number value, finish)
  in
  let literal at word value =
    let rec check index =
      if index = String.length word then (value, at + index)
      else if at + index < size && text.[at + index] = word.[index] then check (index + 1)
      else surprise (at + index)
    in
    check 1
  in
  let rec value at =
    let at = skip at in
    match peek at with
    | '{' -> fields_from (at + 1)
    | '[' ->
        let next = skip (at + 1) in
        if peek next = ']' then (List [], next + 1) else elements [] next
    | '"' ->
        let text, next = string (at + 1) in
        (Text text, next)
    | '-' | '0' .. '9' -> number at
    | 't' -> literal at "true" (Boolean true)
    | 'f' -> literal at "false" (Boolean false)
    | 'n' -> literal at "null" Null
    | _ -> surprise at
  and elements known at =
    let item, next = value at in
    let next = skip next in
    match peek next with
    | ',' -> elements (item :: known) (next + 1)
    | ']' -> (List (List.rev (item :: known)), next + 1)
    | _ -> fail next "Expected ',' or ']' after array element"
  and fields_from at =
    let at = skip at in
    match peek at with
    | '}' -> (Record [], at + 1)
    | '"' -> field [] at
    | _ -> fail at "Expected property name or '}'"
  and field known at =
    let name, next = string (at + 1) in
    let next = skip next in
    if peek next <> ':' then fail next "Expected ':' after property name"
    else
      let item, next = value (next + 1) in
      let known = (name, item) :: known in
      let next = skip next in
      match peek next with
      | ',' ->
          let next = skip (next + 1) in
          if peek next = '"' then field known next
          else fail next "Expected double-quoted property name"
      | '}' -> (Record (normalize_fields known), next + 1)
      | _ -> fail next "Expected ',' or '}' after property value"
  in
  match
    let result, next = value 0 in
    let next = skip next in
    if next < size then fail next "Unexpected non-whitespace character after JSON" else result
  with
  | result -> result
  | exception Syntax (at, "") -> Fault.other (unexpected text at)
  | exception Syntax (at, "Unexpected non-whitespace character after JSON") ->
      Fault.other
        (let located = located text at "" in
         "Unexpected non-whitespace character after JSON"
         ^ String.sub located 8 (String.length located - 8))
  | exception Syntax (at, message) -> Fault.other (located text at message)
