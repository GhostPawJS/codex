(* Evaluates platform primitives for the differential tests: one request per line, [op hex...],
   one hex answer per line. *)
open Codex_engine

let of_hex hex =
  String.init (String.length hex / 2) (fun i -> Char.chr (int_of_string ("0x" ^ String.sub hex (2 * i) 2)))

let to_hex text = String.concat "" (List.map (fun c -> Printf.sprintf "%02x" (Char.code c)) (List.of_seq (String.to_seq text)))
let bits hex = Int64.float_of_bits (Int64.of_string ("0x" ^ hex))
let of_bits value = Printf.sprintf "%Lx" (Int64.bits_of_float value)

let answer = function
  | [ "parse"; text ] -> (
      match Json.parse (of_hex text) with
      | json -> Json.print json ^ Json.print_pretty json ^ Json.display json
      | exception error -> Fault.message error)
      |> Unicode.well_formed
  | [ "text"; text ] ->
      let text = of_hex text in
      Json.print
        (Json.list Json.text
           [
             Text.lowercase text; Text.normalize text; Text.trim text; Text.trim_start text;
             Text.collapse_spaces text; Text.replace_spaces text; Text.first 5 text;
             string_of_bool (Text.is_blank text); Num.to_string (Num.of_text text);
             string_of_int (Array.length (Text.units text));
           ])
  | [ "number"; value ] ->
      let value = bits value in
      String.concat " "
        [ Num.to_string value; (if Float.abs value < 1e15 then Num.fixed2 value else "-"); Num.to_string (Num.round value) ]
  | [ "math"; a; b ] -> of_bits (Num.exp (bits a)) ^ " " ^ of_bits (Num.log (bits b))
  | [ "collate"; a; b ] -> string_of_int (compare (Text.compare_keys (Text.sort_key (of_hex a)) (Text.sort_key (of_hex b))) 0)
  | [ "zone"; time ] ->
      let time = bits time in
      let { Calendar.year; month; day; _ } = Calendar.to_local time in
      Dates.show time ^ " "
      ^ Num.to_string (Calendar.of_local ~year ~month ~day ~hour:23 ~minute:59 ~second:59)
      ^ " "
      ^ Num.to_string (Calendar.of_local ~year ~month ~day:(day + 40) ~hour:2 ~minute:30 ~second:0)
  | _ -> "?"

let () =
  try
    while true do
      print_endline (to_hex (answer (String.split_on_char ' ' (input_line stdin))))
    done
  with End_of_file -> ()
