(** SQLite access through any object shaped like Node's [DatabaseSync]. *)

type t
type statement
type row
type col = string
type param
type outcome

external exec : t -> string -> unit = "exec" [@@mel.send]
external close : t -> unit = "close" [@@mel.send]
external prepare : t -> string -> statement = "prepare" [@@mel.send]
external get : statement -> param array -> row option = "get"
[@@mel.send] [@@mel.variadic] [@@mel.return nullable]

external rows : statement -> param array -> row array = "all" [@@mel.send] [@@mel.variadic]
external execute : statement -> param array -> outcome = "run" [@@mel.send] [@@mel.variadic]
external last_rowid : outcome -> int = "lastInsertRowid" [@@mel.get]
external changes : outcome -> int = "changes" [@@mel.get]
external to_number : int -> int = "Number"

(** Whether no transaction is open; an object that cannot tell might have one. *)
let is_idle : t -> bool = [%mel.raw "db => db.isTransaction === false"]

let check db sql = ignore (prepare db sql)

(* {1 Parameters and columns} *)

external of_int : int -> param = "%identity"
external of_real : float -> param = "%identity"
external of_text : string -> param = "%identity"
external of_bytes : Vec.bytes -> param = "%identity"

let no_value : param = [%mel.raw "null"]
let of_text_opt = function Some value -> of_text value | None -> no_value
let of_vec vector = of_bytes (Vec.to_blob vector)
let col _index name : col = name

external int : row -> col -> int = "" [@@mel.get_index]
external real : row -> col -> float = "" [@@mel.get_index]
external text : row -> col -> string = "" [@@mel.get_index]
external int_opt : row -> col -> int option = "" [@@mel.get_index] [@@mel.return nullable]
external real_opt : row -> col -> float option = "" [@@mel.get_index] [@@mel.return nullable]
external text_opt : row -> col -> string option = "" [@@mel.get_index] [@@mel.return nullable]

let vec row col = Vec.of_blob (text row col)

(* {1 Statements} *)

type 'a weak

external weak : statement -> statement weak = "WeakRef" [@@mel.new]
external deref : statement weak -> statement option = "deref" [@@mel.send] [@@mel.return undefined_to_opt]

type prepared

(* A statement keeps its connection alive, so the cache may only hold it weakly. *)
let connections : prepared = [%mel.raw "new WeakMap()"]

external cache_of : prepared -> t -> (string, statement weak) Tbl.t option = "get"
[@@mel.send] [@@mel.return undefined_to_opt]

external remember_cache : prepared -> t -> (string, statement weak) Tbl.t -> unit = "set" [@@mel.send]

let cache db =
  match cache_of connections db with
  | Some cache -> cache
  | None ->
      let cache = Tbl.create () in
      remember_cache connections db cache;
      cache

let compile cache db sql =
  let statement = prepare db sql in
  Tbl.set cache sql (weak statement);
  statement

let statement cache db sql =
  match Tbl.find cache sql with
  | None -> compile cache db sql
  | Some known -> ( match deref known with Some known -> known | None -> compile cache db sql)

(** Runs the cached statement, once more freshly prepared if its connection was reopened. *)
let with_statement db sql params use =
  let cache = cache db and params = Array.of_list params in
  try use (statement cache db sql) params
  with error ->
    if Text.contains (Fault.message error) "finalized" then use (compile cache db sql) params
    else Fault.rethrow error

let one db sql params read =
  match with_statement db sql params get with Some row -> Some (read row) | None -> None

let all db sql params read =
  let rows = with_statement db sql params rows in
  let rec collect index list =
    if index = Array.length rows then list
    else collect (index + 1) (read (Array.unsafe_get rows index) :: list)
  in
  List.rev (collect 0 [])

let iter db sql params visit = Array.iter visit (with_statement db sql params rows)
let run db sql params = ignore (with_statement db sql params execute)
let insert db sql params = to_number (last_rowid (with_statement db sql params execute))
let change db sql params = to_number (changes (with_statement db sql params execute))

(* {1 Transactions} *)

type depths

let depths : depths = [%mel.raw "new WeakMap()"]

external depth_of : depths -> t -> int option = "get" [@@mel.send] [@@mel.return undefined_to_opt]
external set_depth : depths -> t -> int -> unit = "set" [@@mel.send]

type patients

let patients : patients = [%mel.raw "new WeakSet()"]

external is_among : patients -> t -> bool = "has" [@@mel.send]
external add_to : patients -> t -> unit = "add" [@@mel.send]

(** Has write transactions wait for other processes; for connections that codex opened itself. *)
let be_patient db = add_to patients db

let is_patient db = is_among patients db

(** Commits when [body] answers [true], else rolls back, as any exception does; nested calls use
    savepoints. *)
let attempt db body =
  let depth = Option.value (depth_of depths db) ~default:0 in
  let savepoint = "codex_" ^ string_of_int depth in
  let undo () =
    if depth = 0 then exec db "ROLLBACK"
    else (
      exec db ("ROLLBACK TO SAVEPOINT " ^ savepoint);
      exec db ("RELEASE SAVEPOINT " ^ savepoint))
  in
  if depth > 0 then exec db ("SAVEPOINT " ^ savepoint)
  else if is_patient db then Patience.run (exec db) "BEGIN IMMEDIATE"
  else exec db "BEGIN IMMEDIATE";
  set_depth depths db (depth + 1);
  match
    let keep = body () in
    if keep then exec db (if depth = 0 then "COMMIT" else "RELEASE SAVEPOINT " ^ savepoint)
    else undo ();
    keep
  with
  | keep ->
      set_depth depths db depth;
      keep
  | exception error ->
      (try undo () with _ -> ());
      set_depth depths db depth;
      Fault.rethrow error

let transaction db body =
  let result = ref None in
  ignore
    (attempt db (fun () ->
         result := Some (body ());
         true));
  Option.get !result

(** Has several statements see the same state. *)
let reading db body =
  if not (is_idle db) then body ()
  else (
    exec db "BEGIN";
    match body () with
    | result ->
        exec db "COMMIT";
        result
    | exception error ->
        (try exec db "ROLLBACK" with _ -> ());
        Fault.rethrow error)

(* {1 Opening} — command line and MCP server only. *)

let sqlite_open : string -> bool -> t =
  [%mel.raw
    {|(path, readOnly) => {
	const original = process.emitWarning;
	process.emitWarning = (warning, ...rest) => {
		const type = typeof rest[0] === 'object' ? rest[0]?.type : (rest[0] ?? warning?.name);
		const message = warning?.message ?? warning;
		if (type === 'ExperimentalWarning' && message.startsWith('SQLite is an experimental feature')) return;
		Reflect.apply(original, process, [warning, ...rest]);
	};
	let sqlite;
	try {
		sqlite = process.getBuiltinModule('node:sqlite');
	} finally {
		process.emitWarning = original;
	}
	return new sqlite.DatabaseSync(path, { readOnly });
}|}]

let file_url : string -> string = [%mel.raw "path => process.getBuiltinModule('node:url').pathToFileURL(path).href"]
let open_write path = sqlite_open path false
let open_read path = sqlite_open path true

(** Reads without locks or sidecar files; the file must not change meanwhile. *)
let open_immutable path = sqlite_open (file_url path ^ "?immutable=1") true
