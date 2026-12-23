(** Runs tools for a long-lived server.

    Every call opens the database file afresh, so other processes never wait for an idle server;
    only an in-memory database lives as long as the session. *)

type t = { path : string; mutable memory : Db.t option }

let open_ path = { path = Opening.resolve path; memory = None }

let memory session =
  match session.memory with
  | Some db -> db
  | None ->
      let db, _ = Opening.open_write session.path in
      session.memory <- Some db;
      db

let run session (tool : Tools.t) input =
  if session.path = Opening.memory then tool.run (memory session) input
  else
    match Opening.run session.path ~read_only:tool.read_only (fun db -> tool.run db input) with
    | result -> result
    | exception Opening.Refused { message; _ } -> Fault.other message

(** Runs a tool by name; the flag tells whether its result is an error. *)
let call session name input =
  let result = run session (List.find (fun (tool : Tools.t) -> tool.name = name) Tools.all) input in
  (Tool.to_json result, not (Tool.is_ok result))

let close session =
  Option.iter Db.close session.memory;
  session.memory <- None
