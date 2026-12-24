(** Schema creation, migration from every released version, and a cheap currency check. *)

let add_claim = "INSERT INTO beliefs_fts(rowid,claim) VALUES(new.id,new.claim);"

let delete_claim =
  "INSERT INTO beliefs_fts(beliefs_fts,rowid,claim) VALUES('delete',old.id,old.claim);"

(* Stored verbatim in sqlite_master and compared on open: whitespace is significant. *)
let update_trigger =
  "beliefs_au AFTER UPDATE OF claim ON beliefs BEGIN\n\t\t\t" ^ delete_claim ^ "\n\t\t\t" ^ add_claim
  ^ "\n\t\tEND"

let search =
  "\n\t\tCREATE VIRTUAL TABLE IF NOT EXISTS beliefs_fts USING fts5(\n\
   \t\t\tclaim,\n\
   \t\t\tcontent='beliefs',\n\
   \t\t\tcontent_rowid='id',\n\
   \t\t\ttokenize='porter unicode61'\n\
   \t\t);\n\
   \t\tCREATE TRIGGER IF NOT EXISTS beliefs_ai AFTER INSERT ON beliefs BEGIN\n\t\t\t" ^ add_claim
  ^ "\n\t\tEND;\n\
     \t\tCREATE TRIGGER IF NOT EXISTS beliefs_ad AFTER DELETE ON beliefs BEGIN\n\t\t\t" ^ delete_claim
  ^ "\n\t\tEND;\n\t\tCREATE TRIGGER IF NOT EXISTS " ^ update_trigger
  ^ ";\n\t\tINSERT INTO beliefs_fts(beliefs_fts) VALUES('rebuild');\n\t"

let tables =
  "CREATE TABLE IF NOT EXISTS query_aliases (\n\
   term TEXT NOT NULL,\n\
   alias TEXT NOT NULL,\n\
   created_at INTEGER NOT NULL,\n\
   PRIMARY KEY(term,alias)\n\
   );\n\
   CREATE TABLE IF NOT EXISTS beliefs (\n\
   id INTEGER PRIMARY KEY,\n\
   claim TEXT NOT NULL,\n\
   claim_normalized TEXT NOT NULL,\n\
   certainty REAL NOT NULL CHECK(certainty>=0 AND certainty<=1),\n\
   evidence INTEGER NOT NULL CHECK(evidence>=1),\n\
   source TEXT NOT NULL CHECK(source IN ('explicit','observed','distilled','inferred')),\n\
   category TEXT NOT NULL CHECK(category IN \
   ('preference','fact','procedure','capability','custom')),\n\
   created_at INTEGER NOT NULL,\n\
   verified_at INTEGER NOT NULL,\n\
   superseded_by INTEGER REFERENCES beliefs(id),\n\
   superseded_reason TEXT,\n\
   provenance TEXT,\n\
   deferred_until INTEGER,\n\
   embedding BLOB NOT NULL,\n\
   embedding_norm REAL NOT NULL,\n\
   embedding_dim INTEGER NOT NULL,\n\
   embedding_version TEXT NOT NULL\n\
   )"

let origin_triggers =
  "CREATE TRIGGER IF NOT EXISTS beliefs_origin_insert AFTER INSERT ON beliefs\n\
   WHEN new.provenance IS NOT NULL BEGIN\n\
   UPDATE beliefs SET provenance_sources=json_array(new.provenance) WHERE id=new.id;\n\
   END;\n\
   CREATE TRIGGER IF NOT EXISTS beliefs_origin_update AFTER UPDATE OF provenance ON beliefs\n\
   WHEN new.provenance IS NOT NULL AND NOT EXISTS\n\
   (SELECT 1 FROM json_each(new.provenance_sources) WHERE value=new.provenance) BEGIN\n\
   UPDATE beliefs SET \
   provenance_sources=json_insert(new.provenance_sources,'$[#]',new.provenance) WHERE id=new.id;\n\
   END;"

let dismissals =
  "\n\t\tCREATE TABLE IF NOT EXISTS dismissals (\n\
   \t\t\tbelief_a INTEGER NOT NULL,\n\
   \t\t\tbelief_b INTEGER NOT NULL,\n\
   \t\t\tdismiss_count INTEGER NOT NULL DEFAULT 0,\n\
   \t\t\tresurface_after INTEGER NOT NULL,\n\
   \t\t\tPRIMARY KEY (belief_a, belief_b)\n\
   \t\t)\n\t"

let c_0 = Db.col 0 "a"
let c_1 = Db.col 1 "b"
let c_2 = Db.col 2 "c"
let object_count = 17

let is_installed db =
  Option.value ~default:false
    (Db.one db
       "SELECT (SELECT count(*) FROM sqlite_master WHERE name IN \
        ('query_aliases','beliefs','beliefs_fts','dismissals','beliefs_ai','beliefs_ad','beliefs_au','beliefs_origin_insert','beliefs_origin_update','beliefs_topic_idx','beliefs_active_idx','beliefs_verified_idx','beliefs_category_idx','beliefs_source_idx','beliefs_foreign_idx','beliefs_review_idx','beliefs_claim_idx')) \
        + (SELECT count(*) FROM pragma_table_info('beliefs') WHERE name IN \
        ('superseded_reason','topic','provenance_sources')) AS a, (SELECT sql = ? FROM \
        sqlite_master WHERE name = 'beliefs_au') AS b"
       [ Db.of_text ("CREATE TRIGGER " ^ update_trigger) ]
       (fun row -> Db.int row c_0 = object_count + 3 && Db.int_opt row c_1 = Some 1))

(** Whether the search index knows as many beliefs as there are. It can fall behind when another
    program writes without the triggers. *)
let is_indexed db =
  match
    Db.one db
      "SELECT (SELECT count(*) FROM beliefs) AS a, (SELECT count(*) FROM beliefs_fts_docsize) AS b"
      []
      (fun row -> Db.int row c_0 = Db.int row c_1)
  with
  | Some same -> same
  | None -> false
  | exception error when Fault.is_own error -> false

let is_current db = is_installed db && is_indexed db

(* Legacy duplicates are consolidated once; later explicit duplicates stay independent. *)
let consolidate_duplicates db =
  let merge (first, evidence) rest =
    Store.inherit_origins db first (List.map fst rest);
    List.iter
      (fun (id, _) ->
        Db.run db
          "UPDATE beliefs SET superseded_by = ?, superseded_reason = 'merged' WHERE id = ?"
          [ Db.of_int first; Db.of_int id ])
      rest;
    Db.run db "UPDATE beliefs SET evidence = ? WHERE id = ?"
      [ Db.of_int (List.fold_left (fun sum (_, e) -> Num.plus sum e) evidence rest); Db.of_int first ]
  in
  let groups = Tbl.create () in
  Db.iter db
    "SELECT claim_normalized AS a, id AS b, evidence AS c FROM beliefs WHERE superseded_by IS NULL \
     ORDER BY id DESC"
    []
    (fun row ->
      let normalized = Db.text row c_0 in
      Tbl.set groups normalized
        ((Db.int row c_1, Db.int row c_2)
        :: Option.value (Tbl.find groups normalized) ~default:[]));
  List.iter
    (fun normalized ->
      match Tbl.find groups normalized with
      | Some (first :: (_ :: _ as rest)) -> merge first rest
      | _ -> ())
    (Tbl.keys groups)

let migrate_origins db =
  Db.exec db "UPDATE beliefs SET provenance = provenance";
  consolidate_duplicates db;
  Db.all db "SELECT id AS a FROM beliefs WHERE superseded_by IS NULL" [] (fun row ->
      Db.int row c_0)
  |> List.iter (fun id -> Store.inherit_origins db id (Store.lineage_ids db id))

let migrate db =
  (* Drop the legacy broad trigger first: provenance backfill would fire nested index updates. *)
  (match
     Db.one db "SELECT sql AS a FROM sqlite_master WHERE name = 'beliefs_au'" [] (fun row ->
         Db.text row c_0)
   with
  | Some sql when sql <> "CREATE TRIGGER " ^ update_trigger ->
      Db.exec db "DROP TRIGGER beliefs_au"
  | _ -> ());
  Db.exec db tables;
  let columns =
    Db.all db "SELECT name AS a FROM pragma_table_info('beliefs')" [] (fun row -> Db.text row c_0)
  in
  let missing name = not (List.mem name columns) in
  List.iter
    (fun name ->
      if missing name then Db.exec db ("ALTER TABLE beliefs ADD COLUMN " ^ name ^ " TEXT"))
    [ "superseded_reason"; "topic" ];
  Db.exec db "CREATE INDEX IF NOT EXISTS beliefs_topic_idx ON beliefs(topic)";
  let needs_origins = missing "provenance_sources" in
  if needs_origins then
    Db.exec db "ALTER TABLE beliefs ADD COLUMN provenance_sources TEXT NOT NULL DEFAULT '[]'";
  Db.exec db origin_triggers;
  if needs_origins then migrate_origins db;
  Db.exec db
    "CREATE INDEX IF NOT EXISTS beliefs_active_idx ON beliefs (superseded_by);CREATE INDEX IF NOT \
     EXISTS beliefs_verified_idx ON beliefs (verified_at DESC);CREATE INDEX IF NOT EXISTS \
     beliefs_category_idx ON beliefs (category);CREATE INDEX IF NOT EXISTS beliefs_source_idx ON \
     beliefs (source)";
  (* All that reviews need of every belief, a thirtieth of the table, in the order they read it. *)
  Db.exec db
    "CREATE INDEX IF NOT EXISTS beliefs_review_idx ON beliefs (superseded_by, id, certainty, \
     evidence, source, category, created_at, verified_at, superseded_reason, deferred_until)";
  Db.exec db
    ("CREATE INDEX IF NOT EXISTS beliefs_foreign_idx ON beliefs (superseded_by) WHERE "
    ^ Belief.has_foreign_entity);
  Db.exec db
    "CREATE INDEX IF NOT EXISTS beliefs_claim_idx ON beliefs (claim_normalized) WHERE superseded_by \
     IS NULL";
  Db.exec db search

(** Creates or upgrades the schema and rebuilds the search index. Joins an open transaction. *)
let install db =
  let nested =
    match Db.exec db "BEGIN IMMEDIATE" with
    | () -> false
    | exception error ->
        if not (Fault.is_nested error) then Fault.rethrow error;
        Db.exec db "SAVEPOINT codex_schema";
        true
  in
  match
    migrate db;
    Db.exec db dismissals;
    Db.exec db (if nested then "RELEASE codex_schema" else "COMMIT")
  with
  | () -> ()
  | exception error ->
      let undo = if nested then "ROLLBACK TO codex_schema; RELEASE codex_schema" else "ROLLBACK" in
      Fault.rethrow (Nesting.insist 100 (fun () -> Db.exec db undo) error)

(** Like {!install}, but a database that is already current costs two quick queries. *)
let ensure db = if not (is_current db) then install db
