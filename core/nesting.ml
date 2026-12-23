(** Transactions for both kinds of [Db]. Nested ones are savepoints. *)

(** Commits when [body] answers [true], else rolls back, as any exception does. *)
let attempt ~exec ~is_patient ~depth ~set_depth body =
  let savepoint = "codex_" ^ string_of_int depth in
  let undo () =
    if depth = 0 then exec "ROLLBACK"
    else (
      exec ("ROLLBACK TO SAVEPOINT " ^ savepoint);
      exec ("RELEASE SAVEPOINT " ^ savepoint))
  in
  if depth > 0 then exec ("SAVEPOINT " ^ savepoint)
  else if is_patient then Patience.run exec "BEGIN IMMEDIATE"
  else exec "BEGIN IMMEDIATE";
  set_depth (depth + 1);
  match
    let keep = body () in
    if keep then exec (if depth = 0 then "COMMIT" else "RELEASE SAVEPOINT " ^ savepoint)
    else undo ();
    keep
  with
  | keep ->
      set_depth depth;
      keep
  | exception error ->
      (try undo () with _ -> ());
      set_depth depth;
      Fault.rethrow error

let transaction attempt body =
  let result = ref None in
  ignore
    (attempt (fun () ->
         result := Some (body ());
         true)
      : bool);
  Option.get !result
