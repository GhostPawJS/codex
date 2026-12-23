(** Unicode behaviour of JavaScript strings, on UTF-8. *)

(* {1 Code points} *)

(** Decodes the code point at [at] and returns it with its byte width. Lone surrogates, which JSON
    escapes can produce, are carried as three bytes; other malformed bytes read as U+FFFD. *)
let decode text at =
  let size = String.length text in
  let byte index = Char.code (String.unsafe_get text index) in
  let continues index = index < size && byte index land 0xc0 = 0x80 in
  let first = byte at in
  if first < 0x80 then (first, 1)
  else if first >= 0xc2 && first < 0xe0 && continues (at + 1) then
    (((first land 0x1f) lsl 6) lor (byte (at + 1) land 0x3f), 2)
  else if first >= 0xe0 && first < 0xf0 && continues (at + 1) && continues (at + 2) then
    let code =
      ((first land 0x0f) lsl 12)
      lor ((byte (at + 1) land 0x3f) lsl 6)
      lor (byte (at + 2) land 0x3f)
    in
    if code >= 0x800 then (code, 3) else (0xfffd, 1)
  else if first >= 0xf0 && first < 0xf5 && continues (at + 1) && continues (at + 2) && continues (at + 3)
  then
    let code =
      ((first land 0x07) lsl 18)
      lor ((byte (at + 1) land 0x3f) lsl 12)
      lor ((byte (at + 2) land 0x3f) lsl 6)
      lor (byte (at + 3) land 0x3f)
    in
    if code >= 0x10000 && code <= 0x10ffff then (code, 4) else (0xfffd, 1)
  else (0xfffd, 1)

let add buffer code =
  let tail shift = Buffer.add_char buffer (Char.unsafe_chr (0x80 lor ((code lsr shift) land 0x3f))) in
  let head byte = Buffer.add_char buffer (Char.unsafe_chr byte) in
  if code < 0x80 then head code
  else if code < 0x800 then (
    head (0xc0 lor (code lsr 6));
    tail 0)
  else if code < 0x10000 then (
    head (0xe0 lor (code lsr 12));
    tail 6;
    tail 0)
  else (
    head (0xf0 lor (code lsr 18));
    tail 12;
    tail 6;
    tail 0)

let is_surrogate code = code >= 0xd800 && code <= 0xdfff

let fold visit state text =
  let size = String.length text in
  let rec go state at =
    if at >= size then state
    else
      let code, width = decode text at in
      go (visit state code) (at + width)
  in
  go state 0

let codes text = Array.of_list (List.rev (fold (fun codes code -> code :: codes) [] text))

(** Decodes foreign bytes as UTF-8 like every JavaScript decoder: each malformed part, and each
    byte of an encoded surrogate, becomes U+FFFD. *)
let of_bytes bytes =
  if String.is_valid_utf_8 bytes then bytes
  else
    let size = String.length bytes in
    let buffer = Buffer.create size in
    let rec go at =
      if at < size then (
        let decoded = String.get_utf_8_uchar bytes at in
        Buffer.add_utf_8_uchar buffer (Uchar.utf_decode_uchar decoded);
        go (at + Uchar.utf_decode_length decoded))
    in
    go 0;
    Buffer.contents buffer

(** Replaces the lone surrogates that JSON escapes leave in a text by U+FFFD, one for each. *)
let well_formed text =
  if String.is_valid_utf_8 text then text
  else
    let size = String.length text in
    let buffer = Buffer.create size in
    let rec go at =
      if at < size then
        let code, width = decode text at in
        if is_surrogate code then (
          add buffer 0xfffd;
          go (at + width))
        else
          let decoded = String.get_utf_8_uchar text at in
          Buffer.add_utf_8_uchar buffer (Uchar.utf_decode_uchar decoded);
          go (at + Uchar.utf_decode_length decoded)
    in
    go 0;
    Buffer.contents buffer

(* {1 White space} *)

let is_space = function
  | 9 | 10 | 11 | 12 | 13 | 32 | 0xa0 | 0x1680 | 0x2028 | 0x2029 | 0x202f | 0x205f | 0x3000 | 0xfeff ->
      true
  | code -> code >= 0x2000 && code <= 0x200a

let rec space_end text at =
  if at >= String.length text then at
  else
    let code, width = decode text at in
    if is_space code then space_end text (at + width) else at

let trim_start text =
  match space_end text 0 with 0 -> text | at -> String.sub text at (String.length text - at)

let trim_end text =
  let rec last at =
    if at = 0 then 0
    else
      let start = ref (at - 1) in
      while !start > 0 && at - !start < 4 && Char.code text.[!start] land 0xc0 = 0x80 do
        decr start
      done;
      let code, width = decode text !start in
      if !start + width = at && is_space code then last !start else at
  in
  let size = String.length text in
  match last size with at when at = size -> text | at -> String.sub text 0 at

let trim text = trim_end (trim_start text)

(* {1 Case} *)

let find_range table stride code =
  let rec search low high =
    if low >= high then -1
    else
      let middle = (low + high) / 2 in
      let at = middle * stride in
      if code < table.(at) then search low middle
      else if code > table.(at + 1) then search (middle + 1) high
      else at
  in
  search 0 (Array.length table / stride)

let within table code = find_range table 2 code >= 0

let lower_code code =
  if code < 0x80 then if code >= 65 && code <= 90 then code + 32 else code
  else
    let table = Unicode_data.lowercase in
    match find_range table 4 code with
    | -1 -> code
    | at -> if (code - table.(at)) mod table.(at + 2) = 0 then code + table.(at + 3) else code

(* A capital sigma that ends a word takes its final form. *)
let is_final_sigma codes at =
  let rec cased index step =
    index >= 0
    && index < Array.length codes
    &&
    if within Unicode_data.case_ignorable codes.(index) then cased (index + step) step
    else within Unicode_data.cased codes.(index)
  in
  cased (at - 1) (-1) && not (cased (at + 1) 1)

let is_ascii text =
  let rec check at = at < 0 || (String.unsafe_get text at < '\128' && check (at - 1)) in
  check (String.length text - 1)

let lowercase text =
  if is_ascii text then String.lowercase_ascii text
  else
    let codes = codes text and buffer = Buffer.create (String.length text) in
    Array.iteri
      (fun at code ->
        if code = 0x130 then Buffer.add_string buffer "i\xcc\x87"
        else if code = 0x3a3 && is_final_sigma codes at then add buffer 0x3c2
        else add buffer (lower_code code))
      codes;
    Buffer.contents buffer

(* {1 Collation} *)

let load_elements () =
  let packed = Unicode_data.collation and table = Hashtbl.create 2048 in
  let rec load at =
    if at < Array.length packed then (
      let count = packed.(at + 1) in
      let element index =
        let base = at + 2 + (3 * index) in
        (packed.(base), packed.(base + 1), packed.(base + 2))
      in
      Hashtbl.replace table packed.(at) (List.init count element);
      load (at + 2 + (3 * count)))
  in
  load 0;
  table

(* Not [lazy], which domains must not force together; at worst two of them load the table. *)
let loaded = Atomic.make None

let elements () =
  match Atomic.get loaded with
  | Some table -> table
  | None ->
      let table = load_elements () in
      Atomic.set loaded (Some table);
      table

(** The weights of a text on three levels: letters, then accents, then case. *)
type sort_key = int list * int list * int list

let sort_key text : sort_key =
  let table = elements () in
  let element code =
    match Hashtbl.find_opt table code with
    | Some elements -> elements
    | None -> if code < 32 || code = 127 then [] else [ (0x10000 + code, 0, 0) ]
  in
  let elements = List.concat_map element (Array.to_list (codes text)) in
  ( List.filter_map (fun (primary, _, _) -> if primary = 0 then None else Some primary) elements,
    List.map (fun (_, secondary, _) -> secondary) elements,
    List.map (fun (_, _, tertiary) -> tertiary) elements )

(** Root-locale order for Latin, Greek, Cyrillic, digits and punctuation; other scripts follow in
    code point order. *)
let compare_keys ((a1, a2, a3) : sort_key) ((b1, b2, b3) : sort_key) =
  let compare = List.compare Int.compare in
  match compare a1 b1 with
  | 0 -> ( match compare a2 b2 with 0 -> compare a3 b3 | order -> order)
  | order -> order
