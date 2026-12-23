(** Numbers with the exact semantics of JavaScript, so both builds print and rank alike. *)

external exp : (float[@unboxed]) -> (float[@unboxed]) = "codex_no_bytecode" "codex_exp" [@@noalloc]
external log : (float[@unboxed]) -> (float[@unboxed]) = "codex_no_bytecode" "codex_log" [@@noalloc]
external print : (float[@unboxed]) -> string = "codex_no_bytecode" "codex_print"

let nan = Float.nan
let min (a : float) (b : float) = if a <> a || a < b then a else b
let max (a : float) (b : float) = if a <> a || a > b then a else b
let pow2 exponent = Float.ldexp 1. exponent

(** Stops the compiler from contracting a product into a fused multiply-add. *)
let unfused (value : float) = Sys.opaque_identity value

let is_finite value = value -. value = 0.
let is_integer value = is_finite value && Float.trunc value = value
let round value = let low = floor value in if value -. low >= 0.5 then low +. 1. else low

(** Shortest decimal that reads back as the same number. *)
let to_string value =
  if Float.abs value < 1e15 && Float.trunc value = value then string_of_int (int_of_float value)
  else if value <> value then "NaN"
  else if value = Float.infinity then "Infinity"
  else if value = Float.neg_infinity then "-Infinity"
  else print value

(** A whole number as JavaScript shows it, which knows 53 bits. *)
let show value =
  if abs value < 1 lsl 53 then string_of_int value else to_string (float_of_int value)

let plus = ( + )

(** Two decimals; exact ties, which are odd multiples of an eighth, round away from zero. *)
let fixed2 value =
  let eighths = Float.abs value *. 8. in
  if is_integer eighths && Float.rem eighths 2. = 1. then
    let whole = Float.trunc value and eighth = int_of_float (Float.rem eighths 8.) in
    (if value < 0. then "-" else "")
    ^ string_of_int (int_of_float (Float.abs whole))
    ^ [| ".13"; ".38"; ".63"; ".88" |].(eighth / 2)
  else
    let text = Printf.sprintf "%.2f" value in
    if value = 0. then "0.00" else text

let is_digit c = c >= '0' && c <= '9'

(* digits [. digits] [e [+-] digits], with at least one mantissa digit *)
let is_decimal text =
  let size = String.length text in
  let rec digits at = if at < size && is_digit text.[at] then digits (at + 1) else at in
  let start = if size > 0 && (text.[0] = '-' || text.[0] = '+') then 1 else 0 in
  let whole = digits start in
  let dot = whole < size && text.[whole] = '.' in
  let mantissa = if dot then digits (whole + 1) else whole in
  let count = mantissa - start - if dot then 1 else 0 in
  count > 0
  && (mantissa = size
     || (text.[mantissa] = 'e' || text.[mantissa] = 'E')
        &&
        let sign = mantissa + 1 in
        let first = if sign < size && (text.[sign] = '-' || text.[sign] = '+') then sign + 1 else sign in
        first < size && digits first = size)

let radix text base =
  let size = String.length text in
  let rec read at value =
    if at = size then value
    else
      let digit =
        match text.[at] with
        | '0' .. '9' as c -> Char.code c - 48
        | 'a' .. 'f' as c -> Char.code c - 87
        | 'A' .. 'F' as c -> Char.code c - 55
        | _ -> 99
      in
      if digit >= base then nan else read (at + 1) ((value *. float_of_int base) +. float_of_int digit)
  in
  if size = 2 then nan else read 2 0.

(** JavaScript's [Number(text)]. *)
let of_text text =
  let text = Unicode.trim text in
  let prefixed letter =
    String.length text >= 2 && text.[0] = '0' && Char.lowercase_ascii text.[1] = letter
  in
  if text = "" then 0.
  else if is_decimal text then float_of_string text
  else if prefixed 'x' then radix text 16
  else if prefixed 'o' then radix text 8
  else if prefixed 'b' then radix text 2
  else
    match text with
    | "Infinity" | "+Infinity" -> Float.infinity
    | "-Infinity" -> Float.neg_infinity
    | _ -> nan
