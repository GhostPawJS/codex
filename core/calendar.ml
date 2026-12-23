(** Proleptic Gregorian calendar arithmetic; only the zone rules come from the platform. *)

type t = { year : int; month : int; day : int; hour : int; minute : int }

(* Years start in March, so leap days fall at the end (Hinnant's days-from-civil). *)
let days_before ~year ~month ~day =
  let year = if month <= 2 then year - 1 else year in
  let era = (if year >= 0 then year else year - 399) / 400 in
  let of_era = year - (era * 400) in
  let of_year = (((153 * if month > 2 then month - 3 else month + 9) + 2) / 5) + day - 1 in
  (era * 146097) + (of_era * 365) + (of_era / 4) - (of_era / 100) + of_year - 719468

(** Milliseconds since the epoch; [day], [hour] and [minute] may overflow their usual range. *)
let of_utc ~year ~month ~day ~hour ~minute ~second =
  (float_of_int (days_before ~year ~month ~day) *. Belief.day_ms)
  +. (float_of_int ((((hour * 60) + minute) * 60) + second) *. 1000.)

(** Local wall time to an instant: the first of two repeated times, the later side of a gap. *)
let of_local ~year ~month ~day ~hour ~minute ~second =
  let wall = of_utc ~year ~month ~day ~hour ~minute ~second in
  let before = Zone.offset (wall -. Belief.day_ms) and after = Zone.offset (wall +. Belief.day_ms) in
  if Zone.offset (wall -. before) <> before && Zone.offset (wall -. after) = after then
    wall -. after
  else wall -. before

let to_local time =
  let wall = time +. Zone.offset time in
  let days = floor (wall /. Belief.day_ms) in
  let minutes = int_of_float ((wall -. Num.unfused (days *. Belief.day_ms)) /. 60_000.) in
  let shifted = int_of_float days + 719468 in
  let era = (if shifted >= 0 then shifted else shifted - 146096) / 146097 in
  let of_era = shifted - (era * 146097) in
  let year = (of_era - (of_era / 1460) + (of_era / 36524) - (of_era / 146096)) / 365 in
  let of_year = of_era - ((365 * year) + (year / 4) - (year / 100)) in
  let month = ((5 * of_year) + 2) / 153 in
  {
    year = year + (era * 400) + (if month >= 10 then 1 else 0);
    month = (if month < 10 then month + 3 else month - 9);
    day = of_year - (((153 * month) + 2) / 5) + 1;
    hour = minutes / 60;
    minute = minutes mod 60;
  }
