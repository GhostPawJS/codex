(* Work must grow with the data at most as fast as the task does. *)

open Hunt.Unit
open Codex_engine

let median work = median_ms ~runs:5 work

(** Beliefs of the size and variety of a real codex. *)
let filled count =
  let db = Sample.fresh () in
  let words = [| "deploys"; "coffee"; "karo"; "prefers"; "friday"; "server"; "invoice"; "review"; "berlin"; "plan" |] in
  let claim i =
    let word k = words.((i / k) mod Array.length words) in
    Printf.sprintf "%s %d: %s %s %d %s" (word 1) (i mod 97) (word 10) (word 100) i (word 7)
  in
  Db.transaction db (fun () ->
      for i = 1 to count do
        ignore (Sample.add db (claim i))
      done);
  db

let small = lazy (filled 1000)
let large = lazy (filled 8000)

(** Eight times the data may take [limit] times as long, where quadratic work would take 64 times.
    Another program can disturb a measurement but not several, so a bad one is repeated. *)
let rec is_linear ?(limit = 20.) ?(attempts = 4) name small large =
  let before = Float.max 0.05 (median small) and after = median large in
  if after > limit *. before then
    if attempts > 1 then is_linear ~limit ~attempts:(attempts - 1) name small large
    else fail (Printf.sprintf "%s: %.2f ms, then %.2f ms" name before after)

let grows work =
  is_linear "time" (fun () -> work (Lazy.force small)) (fun () -> work (Lazy.force large))

let search ?(limit = 20) query db = ignore (Recall.search db query { Recall.defaults with limit } ~now:Sample.start)

let%test_unit "search [budget 5s: fills two databases]" = grows (search "karo prefers coffee")
let%test_unit "search with a typo [budget 5s: reads every claim]" = grows (search "deplyos coffeee")
let%test_unit "search for a common word [budget 5s: many matches]" = grows (search "karo")

let%test_unit "similar beliefs [budget 5s: reads every embedding]" =
  let vector = Embedding.of_tokens [ "karo"; "prefers"; "coffee" ] in
  grows (fun db -> ignore (Nearby.matches db vector ~threshold:0.7))

let%test_unit "flags, status, log and trends [budget 8s: read everything]" =
  let now = Sample.start in
  grows (fun db -> ignore (Review.flags db ~now));
  grows (fun db -> ignore (Review.status db ~by_prefix:true ~now));
  grows (fun db -> ignore (Review.log db ~limit:20.));
  grows (fun db -> ignore (Review.trends db))

let%test "8,000 beliefs are searched for duplicates in a moment [budget 5s: 32 million pairs]" =
  median (fun () -> Review.duplicates (Lazy.force large) ~cross_entity:true ~limit:20 ~now:Sample.start) < 400.

let long count = String.concat " " (List.init count (fun i -> "word" ^ string_of_int i))

let%test "a query of 2,000 words does not hold anyone up [budget 5s: 2,000 lookups]" =
  median (fun () -> search (long 2000) (Lazy.force small)) < 400.

let%test_unit "text work is linear [budget 2s: a megabyte]" =
  let text count = String.concat " " (List.init count (fun i -> "Müller-" ^ string_of_int i)) in
  let small = text 10_000 and large = text 80_000 in
  List.iter
    (fun (name, work) ->
      is_linear ~limit:24. name (fun () -> work small) (fun () -> work large))
    [
      ("tokens", fun text -> ignore (Text.tokens text));
      ("lowercase", fun text -> ignore (Text.lowercase text));
      ("replace", fun text -> ignore (Text.replace_all text "e" "ee"));
      ("JSON", fun text -> ignore (Json.parse (Json.print (Json.text text))));
      ("units", fun text -> ignore (Text.first 1000 text));
    ]

let%test_unit "a chain of 3,000 corrections is followed in a moment [budget 5s: 3,000 corrections]" =
  Sample.with_db (fun db ->
      let first = Sample.add db "version 0" in
      Db.transaction db (fun () ->
          Db.exec db
            "WITH RECURSIVE n(i) AS (SELECT 2 UNION ALL SELECT i + 1 FROM n WHERE i < 3000) INSERT INTO beliefs \
             (id, claim, claim_normalized, certainty, evidence, source, category, created_at, verified_at, \
             embedding, embedding_norm, embedding_dim, embedding_version) SELECT i, 'version ' || i, 'version ' \
             || i, 0.9, 1, 'explicit', 'fact', i, i, x'00000000', 1, 1, '' FROM n; UPDATE beliefs SET \
             superseded_by = id + 1 WHERE id < 3000");
      check "successor" (Store.active_successor db first = Some 3000);
      check "lineage" (List.length (Store.lineage_ids db first) = 3000);
      check "fast" (median (fun () -> ignore (Store.active_successor db first)) < 60.);
      check "erased" (List.length (Revise.erase db 1500) = 3000))

let%test "embedding a claim allocates its vector and little else" =
  let tokens = Text.tokens "karo prefers coffee on fridays" in
  allocated (fun () -> Embedding.of_tokens tokens) < 500

let%test "20,000 prefixes are sorted in a moment [budget 5s: 20,000 names]" =
  let prefixes = List.init 20_000 (fun i -> Printf.sprintf "Prefix %d Ä" (i * 7919 mod 20_011)) in
  median (fun () ->
      List.map (fun name -> (name, Text.sort_key name)) prefixes
      |> List.sort (fun (_, a) (_, b) -> Text.compare_keys a b))
  < 400.

let%test_unit "legacy duplicates are consolidated in linear time [budget 10s: two databases]" =
  let work count =
    let db = Sample.fresh () in
    Db.transaction db (fun () ->
        Db.exec db
          (Printf.sprintf
             "WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < %d) INSERT INTO beliefs \
              (id, claim, claim_normalized, certainty, evidence, source, category, created_at, verified_at, \
              embedding, embedding_norm, embedding_dim, embedding_version) SELECT i, 'claim ' || (i / 2), \
              'claim ' || (i / 2), 0.9, 1, 'explicit', 'fact', i, i, x'00000000', 1, 1, '' FROM n"
             count));
    let started = Sys.time () in
    Db.transaction db (fun () -> Schema.migrate_origins db);
    let took = Sys.time () -. started in
    check "half are left" (Sample.count db "(SELECT COUNT(*) FROM beliefs WHERE superseded_by IS NULL)" = (count / 2) + 1);
    Db.close db;
    took *. 1000.
  in
  let before = Float.max 5. (work 1000) and after = work 8000 in
  check (Printf.sprintf "%.0f ms, then %.0f ms" before after) (after < 24. *. before)
