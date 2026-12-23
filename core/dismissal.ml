(** Proximity pairs judged unrelated, with exponential resurfacing backoff. *)

type t = { belief_a : int; belief_b : int; count : int; resurface_after : float }

let c_count = Db.col 0 "dismiss_count"
let backoff_days = 7.
let backoff_days_max = 90.

let ordered (a : int) b =
  if a = b then Fault.other "Dismissal pairs must reference two distinct beliefs."
  else if a < b then (a, b)
  else (b, a)

(** Counts one more dismissal. Unlike other writes it may be part of a transaction of the caller. *)
let record db a b ~now =
  let belief_a, belief_b = ordered a b in
  let dismiss () =
      let previous =
        Db.one db "SELECT dismiss_count FROM dismissals WHERE belief_a = ? AND belief_b = ?"
          [ Db.of_int belief_a; Db.of_int belief_b ]
          (fun row -> Db.int row c_count)
      in
      let count = 1 + Option.value previous ~default:0 in
      let days = Num.min backoff_days_max (backoff_days *. Num.pow2 (count - 1)) in
      let resurface_after = now +. (days *. Belief.day_ms) in
      Db.run db
        "INSERT INTO dismissals (belief_a, belief_b, dismiss_count, resurface_after) VALUES (?, ?, ?, \
         ?) ON CONFLICT (belief_a, belief_b) DO UPDATE SET dismiss_count = excluded.dismiss_count, \
         resurface_after = excluded.resurface_after"
        [ Db.of_int belief_a; Db.of_int belief_b; Db.of_int count; Db.of_real resurface_after ];
      { belief_a; belief_b; count; resurface_after }
  in
  match Nearby.transaction db (fun _ -> dismiss ()) with
  | dismissal -> dismissal
  | exception error -> if Fault.is_nested error then dismiss () else Fault.rethrow error

let c_other = Db.col 0 "other"

(** Beliefs currently hidden from the proximity list of [id]. *)
let hidden_from db id ~now =
  Db.all db
    "SELECT CASE WHEN belief_a = ? THEN belief_b ELSE belief_a END AS other FROM dismissals WHERE \
     (belief_a = ? OR belief_b = ?) AND resurface_after > ?"
    [ Db.of_int id; Db.of_int id; Db.of_int id; Db.of_real now ]
    (fun row -> Db.int row c_other)
