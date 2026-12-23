(** String operations used by the core. Lengths and offsets are only ever applied to ASCII. *)

let length = String.length
let code text index = Char.code (String.unsafe_get text index)
let concat = String.concat
let sub = String.sub
let trim = Unicode.trim
let trim_start = Unicode.trim_start
let lowercase = Unicode.lowercase
let capitalize = String.capitalize_ascii

type sort_key = Unicode.sort_key

let sort_key = Unicode.sort_key
let compare_keys = Unicode.compare_keys
let is_blank text = Unicode.space_end text 0 = String.length text
let starts_with text prefix = String.starts_with ~prefix text
let ends_with text suffix = String.ends_with ~suffix text
let pad_end text width = text ^ String.make (max 0 (width - String.length text)) ' '
let pad_number number = if number < 10 then "0" ^ string_of_int number else string_of_int number
let is_digits text = text <> "" && String.for_all (fun c -> c >= '0' && c <= '9') text

(** Byte offset of [pattern] at or after [from]. *)
let find_from text from pattern =
  let size = String.length pattern in
  let last = String.length text - size in
  let rec matches at k = k = size || (String.unsafe_get text (at + k) = String.unsafe_get pattern k && matches at (k + 1)) in
  let rec search at =
    if at > last then -1 else if matches at 0 then at else search (at + 1)
  in
  search from

let index text pattern = match find_from text 0 pattern with -1 -> None | at -> Some at
let contains text pattern = find_from text 0 pattern >= 0

let replace_all text pattern replacement =
  match find_from text 0 pattern with
  | -1 -> text
  | first ->
      let buffer = Buffer.create (String.length text + 16) in
      let rec go from at =
        Buffer.add_substring buffer text from (at - from);
        Buffer.add_string buffer replacement;
        let next = at + String.length pattern in
        match find_from text next pattern with
        | -1 -> Buffer.add_substring buffer text next (String.length text - next)
        | found -> go next found
      in
      go 0 first;
      Buffer.contents buffer

(** Claim identity: lowercase ASCII letters and digits, any other run becomes one space. *)
let normalize text =
  let size = String.length text in
  let out = Bytes.create (size + 1) in
  let gap = ref false and used = ref 0 in
  let put c =
    if !gap && !used > 0 then (
      Bytes.unsafe_set out !used ' ';
      incr used);
    gap := false;
    Bytes.unsafe_set out !used c;
    incr used
  in
  let at = ref 0 in
  while !at < size do
    (match String.unsafe_get text !at with
    | ('a' .. 'z' | '0' .. '9') as c -> put c
    | 'A' .. 'Z' as c -> put (Char.unsafe_chr (Char.code c + 32))
    (* Two capitals outside ASCII have ASCII lowercase forms: dotted I and the Kelvin sign. *)
    | '\xc4' when !at + 1 < size && String.unsafe_get text (!at + 1) = '\xb0' ->
        put 'i';
        gap := true;
        incr at
    | '\xe2' when !at + 2 < size && text.[!at + 1] = '\x84' && text.[!at + 2] = '\xaa' ->
        put 'k';
        at := !at + 2
    | _ -> gap := true);
    incr at
  done;
  Bytes.sub_string out 0 !used

(** The words of the normalized text. *)
let tokens text = match normalize text with "" -> [] | normal -> String.split_on_char ' ' normal

(** Whether one of the {!tokens} within these lengths, at least 1, satisfies [test]. *)
let has_token text ~shortest ~longest test =
  let normal = normalize text in
  let size = String.length normal in
  let rec word start at =
    if at < size && String.unsafe_get normal at <> ' ' then word start (at + 1)
    else
      let length = at - start in
      (length >= shortest && length <= longest && test (String.sub normal start length))
      || (at < size && word (at + 1) (at + 1))
  in
  word 0 0

(** Calls [visit] with every maximal run outside white space. *)
let words text =
  let size = String.length text in
  let rec word start at =
    if at >= size then [ String.sub text start (at - start) ]
    else
      let code, width = Unicode.decode text at in
      if Unicode.is_space code then String.sub text start (at - start) :: next at
      else word start (at + width)
  and next at =
    let start = Unicode.space_end text at in
    if start >= size then [] else word start start
  in
  next 0

(** Every run of white space becomes a single space. *)
let replace_spaces text =
  let inner = String.concat " " (words text) in
  if text = "" then ""
  else if inner = "" then " "
  else
    let last = String.length (Unicode.trim_end text) < String.length text in
    (if Unicode.space_end text 0 > 0 then " " else "") ^ inner ^ if last then " " else ""

let collapse_spaces text = String.concat " " (words text)

(** The inside of a text wrapped in double quotes. *)
let quoted text =
  let size = String.length text in
  if size >= 2 && text.[0] = '"' && text.[size - 1] = '"' then Some (String.sub text 1 (size - 2))
  else None

let before_colon text = Option.map (String.sub text 0) (String.index_opt text ':')

(** Whether some space-separated word of [words] starts with [token]. *)
let opens_word words token =
  let rec search from =
    match find_from words from token with
    | -1 -> false
    | at -> at = 0 || String.unsafe_get words (at - 1) = ' ' || search (at + 1)
  in
  search 0

let lines text =
  List.map
    (fun line ->
      let size = String.length line in
      if size > 0 && line.[size - 1] = '\r' then String.sub line 0 (size - 1) else line)
    (String.split_on_char '\n' text)

(** With U+FFFD for half surrogate pairs, as SQLite takes it. *)
let well_formed text = if String.contains text '\xed' then Unicode.well_formed text else text

(** The text as it reads back from the database: well formed and ending at the first NUL. *)
let stored text =
  let text = well_formed text in
  match String.index_opt text '\000' with Some at -> String.sub text 0 at | None -> text

(** UTF-16 code units. *)
let units text =
  let split units code =
    if code < 0x10000 then code :: units
    else
      let rest = code - 0x10000 in
      (0xdc00 lor (rest land 0x3ff)) :: (0xd800 lor (rest lsr 10)) :: units
  in
  Array.of_list (List.rev (Unicode.fold split [] text))

(** The first [count] UTF-16 code units. *)
let first count text =
  if String.length text <= count then text
  else
    let buffer = Buffer.create (4 * count) in
    let rec go at used =
      if at < String.length text && used < count then
        let code, width = Unicode.decode text at in
        if code < 0x10000 then (
          Unicode.add buffer code;
          go (at + width) (used + 1))
        else if used + 2 <= count then (
          Unicode.add buffer code;
          go (at + width) (used + 2))
        else Unicode.add buffer (0xd800 lor ((code - 0x10000) lsr 10))
    in
    go 0 0;
    Buffer.contents buffer
