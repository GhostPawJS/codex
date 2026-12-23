(** Dates accepted on the command line, resolved in the process time zone. *)

exception Invalid of string

let max_time = 8.64e15
let max_safe = 9007199254740991.
let is_digit text index = let c = Text.code text index in c >= 48 && c <= 57

(** [matches "dddd-dd-dd" text]: [d] stands for a digit, everything else for itself. *)
let matches pattern text =
  Text.length pattern = Text.length text
  &&
  let rec check index =
    index = Text.length text
    || (if Text.code pattern index = 100 then is_digit text index
        else Text.code pattern index = Text.code text index)
       && check (index + 1)
  in
  check 0

let number text start length = int_of_float (Num.of_text (Text.sub text start length))

let days_in_month year month =
  match month with
  | 2 -> if year mod 4 = 0 && (year mod 100 <> 0 || year mod 400 = 0) then 29 else 28
  | 4 | 6 | 9 | 11 -> 30
  | _ -> 31

let end_of_day year month day = Calendar.of_local ~year ~month ~day ~hour:23 ~minute:59 ~second:59 +. 999.

let calendar_day invalid ~year ~month ~day =
  if month < 1 || month > 12 || day < 1 || day > days_in_month year month then raise invalid
  else
    let time = end_of_day year month day in
    let local = Calendar.to_local time in
    (* Samoa, for one, has no 30 December 2011. *)
    if local.year = year && local.month = month && local.day = day then time else raise invalid

let iso_day invalid text =
  calendar_day invalid ~year:(number text 0 4) ~month:(number text 5 2) ~day:(number text 8 2)

(* YYYY-MM-DDTHH:MM[:SS[.fff]](Z|+HH:MM) *)
let instant invalid text =
  let length = Text.length text in
  let zone =
    if length > 16 && Text.ends_with text "Z" then length - 1
    else
      let start = length - 6 in
      if start >= 16 && (matches "+dd:dd" (Text.sub text start 6) || matches "-dd:dd" (Text.sub text start 6))
      then start
      else raise invalid
  in
  if not (matches "dddd-dd-ddTdd:dd" (Text.sub text 0 16)) then raise invalid;
  let clock = Text.sub text 16 (zone - 16) in
  let fraction_ok =
    let size = Text.length clock in
    let rec digits index = index = size || (is_digit clock index && digits (index + 1)) in
    size = 0
    || (size = 3 && matches ":dd" clock)
    || (size > 4 && matches ":dd." (Text.sub clock 0 4) && digits 4)
  in
  if not fraction_ok then raise invalid;
  let date = Text.sub text 0 10 in
  ignore (iso_day (Invalid date) date);
  let hour = number text 11 2 and minute = number text 14 2 in
  let second = if clock = "" then 0 else number clock 1 2 in
  let millis =
    if Text.length clock <= 4 then 0
    else
      let digits = Text.sub clock 4 (min 3 (Text.length clock - 4)) in
      number (digits ^ Text.sub "00" 0 (3 - Text.length digits)) 0 3
  in
  let offset =
    if zone = length - 1 then 0
    else
      let hours = number text (zone + 1) 2 and minutes = number text (zone + 4) 2 in
      if hours > 23 || minutes > 59 then raise invalid
      else if Text.code text zone = 45 then -((hours * 60) + minutes)
      else (hours * 60) + minutes
  in
  if minute > 59 || second > 59 || hour > 24 || (hour = 24 && (minute + second > 0 || (clock <> "" && Num.of_text ("0" ^ Text.sub clock 3 (Text.length clock - 3)) > 0.))) then
    raise invalid;
  Calendar.of_utc ~year:(number text 0 4) ~month:(number text 5 2) ~day:(number text 8 2) ~hour
    ~minute:(minute - offset) ~second
  +. float_of_int millis

let relative_days text =
  match text with
  | "today" -> Some 0.
  | "tomorrow" -> Some 1.
  | _ when Text.ends_with text "d" ->
      let count = Text.sub text 0 (Text.length text - 1) in
      let digits =
        if Text.starts_with count "+" || Text.starts_with count "-" then
          Text.sub count 1 (Text.length count - 1)
        else count
      in
      if Text.is_digits digits then Some (Num.of_text count) else None
  | _ -> None

let resolve text ~today =
  let invalid = Invalid text in
  let unsigned = if Text.starts_with text "-" then Text.sub text 1 (Text.length text - 1) else text in
  let time =
    if Text.is_digits unsigned then
      let value = Num.of_text text in
      if Num.max value (-.value) > max_safe then raise invalid else value
    else if matches "dddd-dd-dd" text then iso_day invalid text
    else if matches "dd.dd.dddd" text then
      calendar_day invalid ~year:(number text 6 4) ~month:(number text 3 2) ~day:(number text 0 2)
    else
      match relative_days text with
      | Some days ->
          if Num.max days (-.days) > 1e8 then raise invalid
          else
            let { Calendar.year; month; day; _ } = Calendar.to_local today in
            end_of_day year month (day + int_of_float days)
      | None -> instant invalid text
  in
  if Num.max time (-.time) <= max_time then time else raise invalid

let complain ~flag text =
  "Invalid --" ^ flag ^ " \"" ^ text
  ^ "\". Use YYYY-MM-DD, DD.MM.YYYY, today, tomorrow, +3d, ISO date-time or epoch ms."

let pad = Text.pad_number

(** [2026-01-31 09:05 GMT+1] *)
let show time =
  let { Calendar.year; month; day; hour; minute } = Calendar.to_local time in
  string_of_int year ^ "-" ^ pad month ^ "-" ^ pad day ^ " " ^ pad hour ^ ":" ^ pad minute ^ " "
  ^ Zone.name time
