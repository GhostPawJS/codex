(** SQLite access over the vendored engine. Statements are prepared once per connection. *)

type handle [@@immediate]
type statement [@@immediate]
type row = statement
type col = int
type param = Null | Integer of int | Real of float | Text of string | Blob of string

external sqlite_open : string -> int -> handle = "codex_db_open"
external sqlite_close : handle -> unit = "codex_db_close"
external sqlite_exec : handle -> string -> unit = "codex_db_exec"
external sqlite_prepare : handle -> string -> statement = "codex_db_prepare"
external finalize : statement -> unit = "codex_db_finalize" [@@noalloc]
external bind : statement -> param list -> unit = "codex_db_bind"
external step : statement -> bool = "codex_db_step"
external reset : statement -> unit = "codex_db_reset" [@@noalloc]
external last_rowid : handle -> int = "codex_db_rowid" [@@noalloc]
external changes : handle -> int = "codex_db_changes" [@@noalloc]
external sqlite_idle : handle -> bool = "codex_db_idle" [@@noalloc]
external int : row -> col -> int = "codex_col_int" [@@noalloc]
external real : row -> (col[@untagged]) -> (float[@unboxed]) = "codex_no_bytecode" "codex_col_real" [@@noalloc]
external text : row -> col -> string = "codex_col_text"
external blob : row -> col -> string = "codex_col_blob"
external is_null : row -> col -> bool = "codex_col_null" [@@noalloc]

type cached = { statement : statement; mutable busy : bool }

type kept = Kept : 'a Type.Id.t * 'a -> kept

type t = {
  handle : handle;
  statements : (string, cached) Hashtbl.t;
  mutable depth : int;
  mutable patient : bool;
  mutable running : int;  (** statements being stepped through right now *)
  mutable is_open : bool;
  mutable kept : kept list;  (** see {!Slot} *)
}

(* {1 Connections} *)

type mode = Write | Read

let connect path mode =
  let handle = sqlite_open path (match mode with Write -> 0 | Read -> 1) in
  { handle; statements = Hashtbl.create 32; depth = 0; patient = false; running = 0; is_open = true; kept = [] }

let open_write path = connect path Write
let open_read path = connect path Read

(** Reads without locks or sidecar files; the file must not change meanwhile. *)
let open_immutable path =
  let uri = Buffer.create (String.length path + 32) in
  Buffer.add_string uri "file://";
  String.iter
    (function
      | ('a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '/' | '-' | '_' | '.' | '~') as c ->
          Buffer.add_char uri c
      | c -> Printf.bprintf uri "%%%02X" (Char.code c))
    path;
  Buffer.add_string uri "?immutable=1";
  connect (Buffer.contents uri) Read

let demand_open db = if not db.is_open then Fault.other "database is not open"

let close db =
  demand_open db;
  if db.running > 0 then Fault.other "database is in use";
  db.is_open <- false;
  db.kept <- [];
  Hashtbl.iter (fun _ cached -> finalize cached.statement) db.statements;
  Hashtbl.reset db.statements;
  sqlite_close db.handle

let exec db sql =
  demand_open db;
  sqlite_exec db.handle sql

(** Whether no transaction is open, not even one that a caller began with {!exec}. *)
let is_idle db =
  demand_open db;
  sqlite_idle db.handle

let prepare db sql =
  demand_open db;
  sqlite_prepare db.handle sql

let check db sql = finalize (prepare db sql)

(* {1 Parameters and columns} *)

let of_int value = Integer value
let of_real value = Real value
let of_text value = Text value
let of_text_opt = function Some value -> Text value | None -> Null
let of_vec (value : Vec.t) = Blob value
let col index _name : col = index
let int_opt row col = if is_null row col then None else Some (int row col)
let real_opt row col = if is_null row col then None else Some (real row col)
let text_opt row col = if is_null row col then None else Some (text row col)

let vec row col : Vec.t option =
  match blob row col with "" -> None | vector -> Some vector

(* {1 Statements} *)

(** Runs [use] on the cached statement; a nested use of the same SQL gets its own. *)
let with_statement db sql params use =
  demand_open db;
  let cached, nested =
    match Hashtbl.find_opt db.statements sql with
    | Some ({ busy = false; _ } as cached) -> (cached, false)
    | Some _ -> ({ statement = prepare db sql; busy = false }, true)
    | None ->
        let cached = { statement = prepare db sql; busy = false } in
        Hashtbl.add db.statements sql cached;
        (cached, false)
  in
  cached.busy <- true;
  db.running <- db.running + 1;
  let release () =
    db.running <- db.running - 1;
    if nested then finalize cached.statement
    else (
      reset cached.statement;
      cached.busy <- false)
  in
  match
    bind cached.statement params;
    use cached.statement
  with
  | result ->
      release ();
      result
  | exception error ->
      release ();
      raise error

let one db sql params read =
  with_statement db sql params (fun row -> if step row then Some (read row) else None)

let all db sql params read =
  with_statement db sql params (fun row ->
      let[@tail_mod_cons] rec rows () =
        if step row then
          let value = read row in
          value :: rows ()
        else []
      in
      rows ())

let iter db sql params visit =
  with_statement db sql params (fun row ->
      while step row do
        visit row
      done)

let run db sql params = with_statement db sql params (fun row -> ignore (step row))

let insert db sql params =
  run db sql params;
  last_rowid db.handle

let change db sql params =
  run db sql params;
  changes db.handle

(* {1 Transactions} *)

(** Has write transactions wait for other processes; for connections that codex opened itself. *)
let be_patient db = db.patient <- true

(** Commits when [body] answers [true], else rolls back, as any exception does; nested calls use
    savepoints. *)
let attempt db body =
  let depth = db.depth in
  let savepoint = "codex_" ^ string_of_int depth in
  let undo () =
    if depth = 0 then exec db "ROLLBACK"
    else (
      exec db ("ROLLBACK TO SAVEPOINT " ^ savepoint);
      exec db ("RELEASE SAVEPOINT " ^ savepoint))
  in
  if depth > 0 then exec db ("SAVEPOINT " ^ savepoint)
  else if db.patient then Patience.run (exec db) "BEGIN IMMEDIATE"
  else exec db "BEGIN IMMEDIATE";
  db.depth <- depth + 1;
  match
    let keep = body () in
    if keep then exec db (if depth = 0 then "COMMIT" else "RELEASE SAVEPOINT " ^ savepoint)
    else undo ();
    keep
  with
  | keep ->
      db.depth <- depth;
      keep
  | exception error ->
      (try undo () with _ -> ());
      db.depth <- depth;
      Fault.rethrow error

let transaction db body =
  let result = ref None in
  ignore
    (attempt db (fun () ->
         result := Some (body ());
         true));
  Option.get !result
