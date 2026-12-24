(* The native connection, used in ways that would crash C code. *)

open Codex_engine

let refused run = match run () with _ -> "" | exception error -> Fault.message error

let%test_unit "a closed connection refuses everything" =
  let db = Sample.fresh () in
  Db.close db;
  let is_closed name run = Hunt.Unit.check name (refused run = "database is not open") in
  is_closed "close" (fun () -> Db.close db);
  is_closed "exec" (fun () -> Db.exec db "SELECT 1");
  is_closed "check" (fun () -> Db.check db "SELECT 1");
  is_closed "run" (fun () -> Db.run db "SELECT 1" []);
  is_closed "transaction" (fun () -> Db.transaction db ignore);
  is_closed "search" (fun () -> ignore (Recall.search db "tea" Recall.defaults ~now:Sample.start))

let%test_unit "a connection cannot be closed while its rows are read" =
  Sample.with_db (fun db ->
      Sample.add_all db [ "tea"; "coffee" ];
      let seen = ref 0 in
      let message =
        refused (fun () ->
            Db.iter db "SELECT id FROM beliefs" [] (fun _ ->
                incr seen;
                Db.close db))
      in
      Hunt.Unit.check "refused" (message = "database is in use" && !seen = 1);
      Hunt.Unit.check "still open" (Sample.count db "(SELECT COUNT(*) FROM beliefs)" = 2))

let%test_unit "a query may run inside itself" =
  Sample.with_db (fun db ->
      Sample.add_all db [ "tea"; "coffee"; "water" ];
      let ids () = Db.all db "SELECT id FROM beliefs ORDER BY id" [] (fun row -> Db.int row 0) in
      let nested =
        Db.all db "SELECT id FROM beliefs ORDER BY id" [] (fun row -> (Db.int row 0, ids ()))
      in
      Hunt.Unit.check "all" (nested = List.map (fun id -> (id, [ 1; 2; 3 ])) [ 1; 2; 3 ]))

let%test "integers beyond OCaml's saturate" =
  Sample.with_db (fun db ->
      Sample.count db "9223372036854775807" = max_int
      && Sample.count db "-9223372036854775807" = min_int)

let%test_unit "an import stops at a full database and leaves nothing behind" =
  Sample.with_db (fun db ->
      Sample.add_all db [ "tea" ];
      let pages = Sample.count db "(SELECT page_count FROM pragma_page_count)" in
      Db.exec db (Printf.sprintf "PRAGMA max_page_count=%d" (pages + 5));
      let decode index : Remember.input =
        {
          claim = Printf.sprintf "claim number %d" index;
          source = Explicit;
          category = Fact;
          certainty = None;
          provenance = None;
          topic = None;
          allow_duplicate = false;
        }
      in
      let message = refused (fun () -> Import.run db (List.init 500 Fun.id) ~decode ~dry_run:false ~now:Sample.start) in
      Hunt.Unit.check message (Text.contains message "full");
      Hunt.Unit.check "one belief" (Sample.count db "(SELECT COUNT(*) FROM beliefs)" = 1))

let%test_unit "an integer that Node.js could not read is an error, a real number is not" =
  Sample.with_db (fun db ->
      Db.exec db "CREATE TABLE sizes(whole INTEGER, real REAL)";
      Hunt.Unit.check "not written"
        (refused (fun () -> Db.run db "INSERT INTO sizes(whole) VALUES (?)" [ Db.of_real 1e16 ])
        = "Value is too large to be represented as a JavaScript number: 10000000000000000");
      Db.exec db "INSERT INTO sizes VALUES (1e16, 1e16)";
      let read name = Db.one db ("SELECT " ^ name ^ " FROM sizes") [] (fun row -> Db.real row (Db.col 0 name)) in
      let message = refused (fun () -> read "whole") in
      Hunt.Unit.check message
        (message = "Value is too large to be represented as a JavaScript number: 10000000000000000");
      Hunt.Unit.check "real" (read "real" = Some 1e16))

let%test_unit "after SQLite has ended a transaction, nothing more is stored" =
  Sample.with_db (fun db ->
      (* A full disk, for one, ends all of it at once. The trigger does the same. *)
      Db.exec db
        "CREATE TABLE items(x); CREATE TRIGGER full BEFORE INSERT ON items WHEN NEW.x = 2 BEGIN SELECT \
         RAISE(ROLLBACK, 'disk is full'); END";
      let insert x = Db.run db (Printf.sprintf "INSERT INTO items VALUES (%d)" x) [] in
      let nested x = Db.transaction db (fun () -> insert x) in
      let check name store =
        let store x = ignore (refused (fun () -> store x)) in
        let message = refused (fun () -> Db.transaction db (fun () -> List.iter store [ 1; 2; 3 ])) in
        Hunt.Unit.check (name ^ " refused") (message <> "");
        Hunt.Unit.check name (Sample.count db "(SELECT COUNT(*) FROM items)" = 0)
      in
      check "nested" nested;
      check "alone" insert)

let%test_unit "a damaged search index is an error, not an empty result" =
  Sample.with_db (fun db ->
      Sample.add_all db [ "tea is hot"; "coffee is black" ];
      Db.exec db "UPDATE beliefs_fts_data SET block = x'0011' WHERE id > 10";
      let message = refused (fun () -> Recall.search db "tea" Recall.defaults ~now:Sample.start) in
      Hunt.Unit.check message (Text.contains message "corruption"))

let plan db sql =
  Db.all db ("EXPLAIN QUERY PLAN " ^ sql) [] (fun row -> Db.text row 3) |> String.concat "; "

let%test_unit "queries use the indexes made for them" =
  Sample.with_db (fun db ->
      let uses index sql =
        let plan = plan db sql in
        Hunt.Unit.check plan (Text.contains plan index)
      in
      uses "beliefs_foreign_idx" Recall.sql_foreign_entities;
      uses "beliefs_claim_idx" Store.sql_same_claim;
      let superseded = " FROM beliefs WHERE " ^ Store.is_rarely_superseded in
      uses "USING COVERING INDEX beliefs" ("SELECT id" ^ superseded);
      uses "USING COVERING INDEX beliefs_review_idx" ("SELECT id, certainty, superseded_reason" ^ superseded);
      uses "USING COVERING INDEX beliefs_review_idx" Review.sql_status;
      uses "USING COVERING INDEX beliefs_review_idx" Review.sql_growing;
      uses "SCAN beliefs USING COVERING INDEX beliefs_review_idx" Review.sql_log)
