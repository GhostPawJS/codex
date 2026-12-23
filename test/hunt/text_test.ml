(* Text, numbers, JSON and dates: what every other module takes for granted. *)

open Codex_engine
open Hunt.Prop

(* {1 Words} *)

(** ASCII letters and digits in lower case, everything else a gap: the definition, letter by letter. *)
let plain_tokens text =
  let lowered = Unicode.lowercase text in
  let keep c = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') in
  String.map (fun c -> if keep c then c else ' ') lowered
  |> String.split_on_char ' ' |> List.filter (( <> ) "")

let mixed = Gen.(oneof [ string; Sample.claim; map (String.concat "") (list Sample.word) ])

let%prop "tokens follow their definition [budget 500ms: 2,000 texts]" =
  agree ~count:2000 ~print:Print.string ~show:Print.(list string) mixed
    (fun text -> plain_tokens (Unicode.well_formed text))
    (fun text -> Text.tokens (Unicode.well_formed text))

let%prop "normalizing is idempotent" = fun (text : string) ->
  let once = Text.normalize text in
  Text.normalize once = once && Text.tokens once = Text.tokens text

let%prop "lowercase is idempotent" = fun (text : string) ->
  Unicode.lowercase (Unicode.lowercase text) = Unicode.lowercase text

let%prop "well formed text stays as it is" = fun (text : string) ->
  let text = Unicode.well_formed text in
  String.is_valid_utf_8 text && Unicode.well_formed text = text

let%prop "trimming both sides at once or one by one" = fun (text : string) ->
  Text.trim text = Unicode.trim_end (Text.trim_start text)

let%prop "words are what lies between spaces" =
  agree ~print:Print.string ~show:Print.(list string)
    Gen.(map (String.concat "") (list (oneof_list [ "a"; "b"; " "; "\n"; "\t"; "é" ])))
    (fun text ->
      String.map (function '\n' | '\t' -> ' ' | c -> c) text
      |> String.split_on_char ' ' |> List.filter (( <> ) ""))
    Text.words

let small = Gen.(string_size ~gen:(oneof_list [ 'a'; 'b' ]) (int_range 0 8))

let%prop "replacing is splitting and joining" =
  forall ~count:1000 ~print:Print.(triple string string string)
    Gen.(triple small (string_size ~gen:(oneof_list [ 'a'; 'b' ]) (int_range 1 3)) small)
    (fun (text, pattern, by) ->
      let size = String.length pattern in
      let rec naive at =
        if at >= String.length text then ""
        else if at + size <= String.length text && String.sub text at size = pattern then
          by ^ naive (at + size)
        else String.make 1 text.[at] ^ naive (at + 1)
      in
      Text.replace_all text pattern by = naive 0)

let%prop "collation is a total order [budget 400ms: long strings, six comparisons each]" =
  forall ~count:500 ~print:Print.(triple string string string) Gen.(triple mixed mixed mixed)
    (fun (a, b, c) ->
      let sign x = compare x 0 in
      let ( <=? ) x y = Sample.collate x y <= 0 in
      Sample.collate a a = 0
      && sign (Sample.collate a b) = -sign (Sample.collate b a)
      && ((not (a <=? b && b <=? c)) || a <=? c))

(* {1 Similar words} *)

(** Levenshtein's recurrence without any shortcut. *)
let distance a b =
  let cost = Array.make_matrix (String.length a + 1) (String.length b + 1) 0 in
  for i = 0 to String.length a do
    for j = 0 to String.length b do
      cost.(i).(j) <-
        (if i = 0 then j
         else if j = 0 then i
         else
           min
             (1 + min cost.(i - 1).(j) cost.(i).(j - 1))
             (cost.(i - 1).(j - 1) + if a.[i - 1] = b.[j - 1] then 0 else 1))
    done
  done;
  cost.(String.length a).(String.length b)

let similar_words =
  let letters = Gen.oneof_list [ 'a'; 'b'; 'c'; '1'; 'q'; '0' ] in
  Gen.(
    string_size ~gen:letters (int_range 0 12) >>= fun word ->
    list_size (int_range 0 3) (pair (int_range 0 12) letters) >>= fun edits ->
    let edit word (at, letter) =
      let at = min at (String.length word) in
      let rest = String.sub word at (String.length word - at) in
      let head = String.sub word 0 at in
      match (letter, rest) with
      | ('a' | 'b'), _ -> head ^ String.make 1 letter ^ rest
      | 'c', rest when rest <> "" -> head ^ String.sub rest 1 (String.length rest - 1)
      | _, rest when rest <> "" ->
          head ^ String.make 1 letter ^ String.sub rest 1 (String.length rest - 1)
      | _ -> word
    in
    return (word, List.fold_left edit word edits))

let%prop "is_near is the edit distance it promises [budget 1s: 20,000 full matrices]" =
  agree ~count:20_000 ~print:Print.(pair string string) ~show:string_of_bool similar_words
    (fun (a, b) ->
      let short = min (String.length a) (String.length b) in
      let long = max (String.length a) (String.length b) in
      short >= 4 && distance a b <= if long >= 8 then 2 else 1)
    (fun (a, b) -> Recall.(is_near (word a) (word b)))

(* {1 Numbers} *)

let%prop "a number reads back as itself" = fun (value : float) ->
  let text = Num.to_string value in
  value <> value || Float.equal (Num.of_text text) (value +. 0.)

let%prop "no shorter decimal reads back" =
  forall ~count:2000 ~print:Print.float Gen.float (fun value ->
      assume (Num.is_finite value && Float.abs value >= 1e-300);
      let digits text =
        let mantissa = List.hd (String.split_on_char 'e' text) in
        String.to_seq mantissa |> Seq.filter (fun c -> c >= '0' && c <= '9') |> String.of_seq
      in
      let significant text =
        let text = digits text in
        let rec first at = if at < String.length text && text.[at] = '0' then first (at + 1) else at in
        let rec last at = if at > 0 && text.[at - 1] = '0' then last (at - 1) else at in
        max 1 (last (String.length text) - first 0)
      in
      let size = significant (Num.to_string value) in
      size <= 1 || float_of_string (Printf.sprintf "%.*e" (size - 2) value) <> value)

let%prop "rounding to hundredths" =
  forall ~print:Print.float Gen.(float_range 0. 1.) (fun value ->
      Float.abs (float_of_string (Num.fixed2 value) -. value) <= 0.005 +. 1e-12)

(* {1 JSON} *)

type json = Json.t =
  | Undefined
  | Null
  | Boolean of bool
  | Number of float
  | Text of string
  | List of json list
  | Record of (string * json) list

let gen_json =
  Gen.(
    sized_size (int_range 0 20)
    @@ fix (fun self size ->
           let leaf =
             oneof
               [
                 return Null; map (fun b -> Boolean b) bool;
                 map (fun f -> Number f) (oneof [ map float_of_int int; float ]);
                 map (fun s -> Text (Unicode.well_formed s)) string;
               ]
           in
           if size = 0 then leaf
           else
             let key = oneof [ map string_of_int (int_range 0 12); map Unicode.well_formed string ] in
             oneof
               [
                 leaf;
                 map (fun items -> List items) (list_size (int_range 0 5) (self (size / 3)));
                 map (fun fields -> Record fields)
                   (list_size (int_range 0 5) (pair key (self (size / 3))));
               ]))

(** What survives a round trip: numbers JSON can write, and fields in JavaScript's order. *)
let rec canonical = function
  | Number value when not (Num.is_finite value) -> Null
  | Number value -> Number (value +. 0.)
  | List items -> List (List.map canonical items)
  | Record fields ->
      let fields = List.map (fun (key, value) -> (key, canonical value)) fields in
      let last = List.fold_left (fun known (key, value) -> Json.assign known key value) [] fields in
      let index (key, _) = if Text.is_digits key && string_of_int (int_of_string key) = key then int_of_string key else -1 in
      let numbered, named = List.partition (fun field -> Text.is_digits (fst field) && index field >= 0) last in
      Record (List.sort (fun a b -> compare (index a) (index b)) numbered @ named)
  | value -> value

let%prop "JSON reads back" = fun (value : json) ->
  Json.parse (Json.print value) = canonical value
  && Json.parse (Json.print_pretty value) = canonical value

let%prop "damaged JSON is read or refused, never anything else [budget 300ms: 3,000 documents]" =
  forall ~count:3000 ~print:Print.(triple Json.print int char)
    Gen.(triple gen_json nat char)
    (fun (value, at, by) ->
      let text = Bytes.of_string (Json.print value) in
      Bytes.set text (at mod Bytes.length text) by;
      match Json.parse (Unicode.well_formed (Bytes.to_string text)) with
      | read -> Json.parse (Json.print read) = canonical read
      | exception error -> Text.length (Fault.message error) > 0)

let%prop "any text is read or refused" = fun (text : string) ->
  match Json.parse text with _ -> true | exception Json.Syntax _ -> true | exception Fault.Other _ -> true

let%test "deep nesting does not end the program [budget 1s: 200,000 levels]" =
  let depth = 200_000 in
  let text = String.make depth '[' ^ String.make depth ']' in
  Json.print (Json.parse text) = text

let%test "huge numbers become the largest integer, not a small one" =
  Json.to_int (Json.number 1e30) = max_int && Json.to_int (Json.number (-1e30)) = min_int

(* {1 Dates} *)

let%prop "the calendar undoes itself" =
  forall ~count:2000 ~print:Print.float
    Gen.(map (fun minutes -> float_of_int minutes *. 60_000.) (int_range (-2_000_000_000) 2_000_000_000))
    (fun time ->
      let { Calendar.year; month; day; hour; minute } = Calendar.to_local time in
      Calendar.of_local ~year ~month ~day ~hour ~minute ~second:0 = time
      && month >= 1 && month <= 12 && day >= 1
      && day <= Dates.days_in_month year month)

let%prop "a day after a date is the next date" =
  forall ~print:Print.int Gen.(int_range (-700_000) 2_900_000) (fun days ->
      let date days = Calendar.to_local (float_of_int days *. Sample.day) in
      let a = date days and b = date (days + 1) in
      if a.day < Dates.days_in_month a.year a.month then b = { a with day = a.day + 1 }
      else b.day = 1 && (b.month = a.month + 1 || (a.month = 12 && b.month = 1 && b.year = a.year + 1)))

let%prop "a date is understood or named as invalid" =
  forall ~count:3000 ~print:Print.string
    Gen.(
      oneof
        [
          string;
          map (String.concat "")
            (list_size (int_range 1 6)
               (oneof_list [ "2026"; "-"; "02"; "30"; "T"; ":"; "Z"; "+"; "."; "9"; "d"; "today"; "0000" ]));
        ])
    (fun text ->
      match Dates.resolve text ~today:Sample.start with
      | time -> Num.is_finite time && Text.length (Dates.show time) > 0
      | exception Dates.Invalid shown -> Text.length shown >= 0)
