(** Transactions for both kinds of [Db]. Nested ones are savepoints. *)

(** Tries again when a signal handler interrupts it. *)
let rec insist tries run = try run () with _ when tries > 0 -> insist (tries - 1) run

(** Commits when [body] answers [true], else rolls back, as any exception does. Natively, a signal
    handler may raise one between any two steps, even right after the transaction has begun: only
    SQLite knows then whether it has. *)
let attempt ~exec ~is_idle ~is_patient ~depth ~set_depth body =
  let savepoint = "codex_" ^ string_of_int depth in
  let was_idle = depth = 0 && is_idle () and has_begun = ref false in
  let undo () =
    if depth > 0 then (
      exec ("ROLLBACK TO SAVEPOINT " ^ savepoint);
      exec ("RELEASE SAVEPOINT " ^ savepoint))
    else if not (is_idle ()) then exec "ROLLBACK"
  in
  match
    if depth > 0 then exec ("SAVEPOINT " ^ savepoint)
    else if is_patient then Patience.run exec "BEGIN IMMEDIATE"
    else exec "BEGIN IMMEDIATE";
    has_begun := true;
    set_depth (depth + 1);
    let keep = body () in
    if keep then exec (if depth = 0 then "COMMIT" else "RELEASE SAVEPOINT " ^ savepoint)
    else undo ();
    keep
  with
  | keep ->
      set_depth depth;
      keep
  | exception error ->
      set_depth depth;
      (* If it never began, there may be a transaction of the caller's. *)
      if !has_begun || was_idle || depth > 0 then (try insist 100 undo with _ -> ());
      Fault.rethrow error

let transaction attempt body =
  let result = ref None in
  ignore
    (attempt (fun () ->
         result := Some (body ());
         true)
      : bool);
  Option.get !result
