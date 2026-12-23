(** Waiting for other processes. *)

(** How long, in milliseconds, a statement waits for a lock by SQLite's own means. *)
let timeout = "5000"

(* SQLite asks less and less often, up to ten times a second. Among steady writers, that can miss
   the free moment for the whole five seconds, so here it only ever gets to ask a few times. *)
let tries = 350
let set exec milliseconds = exec ("PRAGMA busy_timeout=" ^ milliseconds)

(** Executes [sql], again and again while another connection is in the way. *)
let run exec sql =
  let rec attempt left =
    match exec sql with
    | () -> ()
    | exception error when left > 0 && Fault.is_busy error ->
        Clock.pause ();
        attempt (left - 1)
  in
  match
    set exec "15";
    attempt tries
  with
  | () -> set exec timeout
  | exception error ->
      set exec timeout;
      Fault.rethrow error
