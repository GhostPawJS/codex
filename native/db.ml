(** SQLite access over the vendored engine. Statements are prepared once per connection. *)

type handle [@@immediate]
type statement [@@immediate]
type row = statement
type col = int
type param = Null | Integer of int | Real of float | Text of string | Blob of string

external sqlite_open : string -> int -> handle = "codex_db_open"
external sqlite_close : handle -> unit = "codex_db_close"
external sqlite_exec : handle -> string -> unit = "codex_db_exec"
external number : int -> statement = "%identity"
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
external column_type : row -> col -> int = "codex_col_type" [@@noalloc]

type cached = { mutable statement : statement; mutable busy : bool }

type kept = Kept : 'a Type.Id.t * 'a -> kept

type t = {
  handle : handle;
  statements : (string, cached) Hashtbl.t;
  mutable depth : int;
  mutable patient : bool;
  mutable is_open : bool;
  mutable kept : kept list;  (** see {!Slot} *)
}

(* {1 Connections} *)

type mode = Write | Read

let connect path mode =
  let handle = sqlite_open path (match mode with Write -> 0 | Read -> 1) in
  { handle; statements = Hashtbl.create 32; depth = 0; patient = false; is_open = true; kept = [] }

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

let is_open db = db.is_open
let demand_open db = if not db.is_open then Fault.other "database is not open"

let close db =
  demand_open db;
  if Hashtbl.fold (fun _ cached busy -> busy || cached.busy) db.statements false then
    Fault.other "database is in use";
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

(** As in Node.js, an integer that a float does not hold exactly is an error. What is written is read
    back at once, so this keeps numbers out of a file that the npm package could not read. *)
let real row col =
  let number = real row col in
  if Float.abs number > 9007199254740991. && column_type row col = 1 then
    Fault.other ("Value is too large to be represented as a JavaScript number: " ^ text row col);
  number

let int_opt row col = if is_null row col then None else Some (int row col)
let real_opt row col = if is_null row col then None else Some (real row col)
let text_opt row col = if is_null row col then None else Some (text row col)

let vec row col : Vec.t option =
  match blob row col with "" -> None | vector -> Some vector

(* {1 Statements} *)

let not_yet = number 0

(** Runs [use] on the cached statement; a nested use of the same SQL gets its own.

    A signal handler may raise an exception wherever memory is allocated. Hence what must not be
    forgotten, a new statement or that one is in use, is noted without allocating in between. *)
let with_statement db sql params use =
  demand_open db;
  let cached =
    match Hashtbl.find_opt db.statements sql with
    | Some cached -> cached
    | None ->
        let cached = { statement = not_yet; busy = false } in
        Hashtbl.add db.statements sql cached;
        cached
  in
  if cached.busy then (
    let statement = prepare db sql in
    match
      bind statement params;
      use statement
    with
    | result ->
        finalize statement;
        result
    | exception error ->
        finalize statement;
        raise error)
  else (
    if cached.statement = not_yet then cached.statement <- prepare db sql;
    match
      cached.busy <- true;
      bind cached.statement params;
      use cached.statement
    with
    | result ->
        reset cached.statement;
        cached.busy <- false;
        result
    | exception error ->
        reset cached.statement;
        cached.busy <- false;
        raise error)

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

let run db sql params =
  if db.depth > 0 && sqlite_idle db.handle then Nesting.refuse_rest ();
  with_statement db sql params (fun row -> ignore (step row))

let insert db sql params =
  run db sql params;
  last_rowid db.handle

let change db sql params =
  run db sql params;
  changes db.handle

(* {1 Transactions} *)

(** Has write transactions wait for other processes; for connections that codex opened itself. *)
let be_patient db = db.patient <- true

let attempt db body =
  Nesting.attempt ~exec:(exec db) ~is_idle:(fun () -> is_idle db) ~is_patient:db.patient ~depth:db.depth
    ~set_depth:(fun depth -> db.depth <- depth)
    body

let transaction db body = Nesting.transaction (attempt db) body
