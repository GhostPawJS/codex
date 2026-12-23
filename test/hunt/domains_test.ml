(* An OCaml program may use the library from several domains, each with its own connection. *)

open Codex_engine

let together count work =
  List.init count (fun index -> Domain.spawn (fun () -> work index)) |> List.map Domain.join

let%test "domains collate alike from the start" =
  let sorted () = List.sort Sample.collate (Array.to_list Sample.vocabulary) in
  match together 6 (fun _ -> sorted ()) with first :: rest -> List.for_all (( = ) first) rest | [] -> false

let%test "every domain has its own memory database [budget 3s: 6 times 300 writes]" =
  together 6 (fun index ->
      Sample.with_db (fun db ->
          for i = 1 to 300 do
            ignore (Sample.add db (Printf.sprintf "domain %d claim %d" index i))
          done;
          let found = Recall.search db "domain claim" { Recall.defaults with limit = 1000 } ~now:Sample.start in
          found.hits <> [] && Sample.count db "(SELECT COUNT(*) FROM beliefs)" = 300))
  |> List.for_all Fun.id

let%test_unit "domains share a file without losing a write [budget 10s: 120 commits, each waiting for the disk]" =
  let path = Filename.temp_file "codex" ".db" in
  Sys.remove path;
  Fun.protect ~finally:(fun () ->
      List.iter (fun suffix -> try Sys.remove (path ^ suffix) with Sys_error _ -> ()) [ ""; "-wal"; "-shm" ])
  @@ fun () ->
  let writes = 12 in
  ignore
    (together 5 (fun index ->
         let db, _ = Opening.open_write path in
         for i = 1 to writes do
           ignore (Sample.remember db ~allow_duplicate:false (Printf.sprintf "shared claim %d" i));
           ignore (Sample.add db (Printf.sprintf "own claim %d of %d" i index))
         done;
         Db.close db));
  let db = Db.open_read path in
  Hunt.Unit.check_eq "shared claims once, own claims all" ~expected:(writes + (5 * writes))
    ~got:(Sample.count db "(SELECT COUNT(*) FROM beliefs)");
  Db.close db

let%test_unit "a domain that waits for a lock does not stall the one that holds it [budget 10s: a transaction of 0.3 s, busy domains]" =
  let path = Filename.temp_file "codex" ".db" in
  Sys.remove path;
  Fun.protect ~finally:(fun () ->
      List.iter (fun suffix -> try Sys.remove (path ^ suffix) with Sys_error _ -> ()) [ ""; "-wal"; "-shm" ])
  @@ fun () ->
  let first, _ = Opening.open_write path in
  let holds = Atomic.make false and is_done = Atomic.make false in
  let allocate () = ignore (Sys.opaque_identity (List.init 1000 string_of_int)) in
  let holder =
    Domain.spawn (fun () ->
        Db.transaction first (fun () ->
            Atomic.set holds true;
            let until = Unix.gettimeofday () +. 0.3 in
            while Unix.gettimeofday () < until do
              allocate ()
            done);
        Db.close first)
  in
  let busy = Domain.spawn (fun () -> while not (Atomic.get is_done) do allocate () done) in
  while not (Atomic.get holds) do
    Domain.cpu_relax ()
  done;
  let second, _ = Opening.open_write path in
  let started = Unix.gettimeofday () in
  ignore (Sample.add second "patience");
  let waited = Unix.gettimeofday () -. started in
  Atomic.set is_done true;
  Domain.join holder;
  Domain.join busy;
  Db.close second;
  Hunt.Unit.check (Printf.sprintf "waited %.1f s" waited) (waited < 3.)
