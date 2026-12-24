(* Every function of the public library, on what it promises. *)

let check = Hunt.Unit.check
let now = 1_750_000_000_000.
let day = 86_400_000.

let with_db run = Codex.with_open ":memory:" run
let fact db claim = (Codex.remember db ~now ~source:Explicit ~category:Fact claim).belief
let claims = List.map (fun (belief : Codex.belief) -> belief.claim)

let fails expected run =
  match run () with
  | _ -> check "it was refused" false
  | exception error -> check (Printexc.to_string error) (expected error)

let%test_unit "a belief is remembered, found, corrected and explained" =
  with_db (fun db ->
      let first =
        Codex.remember db ~now ~topic:"drinks" ~provenance:"chat" ~source:Explicit
          ~category:Preference "Karo: prefers green tea"
      in
      check "new" ((not first.duplicate) && first.proximity = []);
      check "certainty of the source" (first.belief.certainty = 0.9);
      let again =
        Codex.remember db ~now ~source:Explicit ~category:Preference "karo prefers GREEN tea"
      in
      check "a duplicate" (again.duplicate && again.belief.id = first.belief.id);
      let other =
        Codex.remember db ~now ~allow_duplicate:true ~certainty:0.4 ~source:Inferred
          ~category:Preference "Karo: prefers green tea"
      in
      check "a wanted duplicate"
        ((not other.duplicate) && List.map (fun (n : Codex.near) -> n.belief.id) other.proximity = [ 1 ]);
      check "skipped"
        ((Codex.remember db ~now ~proximity:false ~source:Explicit ~category:Fact
            "Karo: prefers green teas")
           .proximity = []);
      let confirmed = Codex.confirm db ~now:(now +. day) ~provenance:"mail" first.belief.id in
      check "confirmed" (confirmed.evidence = 2 && confirmed.certainty > 0.9);
      check "origins" (confirmed.origins = [ "chat"; "mail" ]);
      let corrected = Codex.correct db ~now ~certainty:0.8 first.belief.id "Karo: prefers coffee" in
      check "successor"
        (corrected.superseded_id = first.belief.id && corrected.belief.topic = Some "drinks");
      check "lineage"
        (claims (Codex.lineage db ~now corrected.belief.id)
        = [ "Karo: prefers green tea"; "Karo: prefers coffee" ]);
      match Codex.recall db ~now ~limit:1 ~category:Preference ~topic:"drinks" "what does karo prefer" with
      | [ hit ] -> check hit.belief.claim (hit.belief.id = corrected.belief.id)
      | hits -> check (string_of_int (List.length hits)) false)

let%test_unit "beliefs are merged, deferred, forgotten and deleted" =
  with_db (fun db ->
      let a = fact db "Solar panels face south" and b = fact db "The panels point southwards" in
      let merged = Codex.merge db ~now ~claim:"Panels face south" [ a.id; b.id ] in
      check "merged" (merged.evidence = 2 && Codex.find db ~now a.id <> None);
      let gone = fact db "Rain is likely" in
      let forgotten = Codex.forget db ~now gone.id in
      check "forgotten" (forgotten.superseded_by = Some gone.id);
      let kept = fact db "Sun is likely" in
      check "forgotten for another"
        ((Codex.forget db ~now ~successor:merged.id kept.id).superseded_by = Some merged.id);
      check "listed" (claims (Codex.list db ~now ()) = [ "Panels face south" ]);
      let later = now +. (400. *. day) in
      check "stale" (List.length (Codex.flags db ~now:later ()) = 1);
      check "until" ((Codex.defer db ~now ~until:(later +. day) merged.id).deferred_until <> None);
      check "deferred" (Codex.flags db ~now:later () = []);
      check "all of it" (List.length (Codex.delete db merged.id) = 4);
      check "nothing left" (Codex.find db merged.id = None && Codex.lineage db merged.id = []))

let%test_unit "similar beliefs are paired until they are dismissed" =
  with_db (fun db ->
      let a = fact db "Backups run every night at two" in
      let b = fact db "Backups run every night at three" in
      let near () = List.map (fun (n : Codex.near) -> n.belief.id) (Codex.proximity db ~now a.id) in
      check "near" (near () = [ b.id ]);
      check "near enough" (Codex.proximity db ~now ~threshold:0.999 a.id = []);
      check "paired"
        (List.map (fun (p : Codex.pair) -> (p.a, p.b)) (Codex.duplicates db ~now ()) = [ (a.id, b.id) ]);
      let dismissal = Codex.dismiss db ~now b.id a.id in
      check "ordered" (dismissal.belief_a = a.id && dismissal.count = 1);
      check "hidden" (near () = [] && Codex.duplicates db ~now ~cross_entity:true () = []))

let%test_unit "a time that Node.js could not read is not stored" =
  with_db (fun db ->
      let late = 1.7e18 in
      let known = (fact db "Karo likes tea").id in
      let item : Codex.item =
        { claim = "Bo likes milk"; source = Observed; category = Fact; topic = None; provenance = None;
          certainty = None; allow_duplicate = false }
      in
      let is_refused = function Codex.Storage _ | Codex.Error _ | Codex.Refused _ -> true | _ -> false in
      fails is_refused (fun () ->
          ignore (Codex.remember db ~now:late ~source:Explicit ~category:Fact "Bo likes milk"));
      check "not imported" (not (Codex.import db ~now:late [ item ]).committed);
      check "only what was known" (List.map (fun (b : Codex.belief) -> b.id) (Codex.list db ~now ()) = [ known ]))

let%test_unit "an import is all or nothing" =
  with_db (fun db ->
      let item claim : Codex.item =
        {
          claim;
          source = Observed;
          category = Fact;
          certainty = None;
          provenance = None;
          topic = None;
          allow_duplicate = false;
        }
      in
      let refused = Codex.import db ~now [ item "One thing"; item " " ] in
      check "refused" ((not refused.committed) && List.length refused.items = 2);
      check "tried" (not (Codex.import db ~now ~dry_run:true [ item "One thing" ]).committed);
      check "still empty" (Codex.list db () = []);
      check "imported" (Codex.import db ~now [ item "One thing"; item "Another" ]).committed;
      check "both" (List.length (Codex.list db ()) = 2))

let%test_unit "the portfolio is summed up" =
  with_db (fun db ->
      let first = fact db "Karo: likes tea" in
      ignore (fact db "Mira: likes coffee");
      ignore (Codex.correct db ~now first.id "Karo: likes mate");
      let status = Codex.status db ~now ~by_prefix:true () in
      check "counts" (status.active = 2 && status.total = 3);
      check "prefixes" (status.prefixes = Some [ ("Karo", 1); ("Mira", 1) ]);
      check "trends" ((Codex.trends db).revised_high_certainty = 1);
      check "log"
        (List.map (fun (e : Codex.entry) -> e.kind) (Codex.log db ~limit:9 ())
        = [ "remembered"; "remembered"; "revised" ]))

let%test_unit "aliases widen a search" =
  with_db (fun db ->
      ignore (fact db "The warrior wears plate");
      check "unknown" (Codex.recall db "class" = []);
      Codex.add_alias db ~now "class" "warrior";
      check "listed" (List.map (fun (a : Codex.alias) -> a.alias) (Codex.aliases db) = [ "warrior" ]);
      check "found" (List.length (Codex.recall db "class") = 1);
      check "as an expression" (List.length (Codex.recall db ~raw:true "warr* AND plate") = 1);
      check "removed once" (Codex.remove_alias db "class" "warrior");
      check "not twice" (not (Codex.remove_alias db "class" "warrior")))

let%test_unit "tools answer in JSON" =
  with_db (fun db ->
      check "eight" (List.length Codex.tools = 8);
      let call name input = Codex.call_tool db ~name input in
      check "remembered"
        (Result.is_ok
           (call "remember_belief" {|{"claim":"Tea is hot","source":"explicit","category":"fact"}|}));
      check "searched" (Result.is_ok (call "search_codex" {|{"query":"tea"}|}));
      check "explained" (Result.is_error (call "search_codex" "{}"));
      fails (function Codex.Refused _ -> true | _ -> false) (fun () -> call "brew_tea" "{}");
      fails (function Codex.Refused _ -> true | _ -> false) (fun () -> call "search_codex" "{"))

let%test_unit "what cannot be done raises what the interface says" =
  with_db (fun db ->
      let is code = function Codex.Error (other, _) -> other = code | _ -> false in
      fails (is Validation) (fun () -> ignore (fact db "  "));
      fails (is Not_found) (fun () -> ignore (Codex.confirm db 7));
      fails (function Codex.Refused _ -> true | _ -> false) (fun () -> ignore (Codex.open_ "/dev/null/x.db"));
      let path = Filename.temp_file "codex-library" ".db" in
      Out_channel.with_open_bin path (fun file -> output_string file (String.make 9000 'x'));
      Fun.protect
        ~finally:(fun () -> Sys.remove path)
        (fun () ->
          fails (function Codex.Storage (26, _) -> true | _ -> false) (fun () -> ignore (Codex.open_ path))))

let%test_unit "a file is created, read without a trace, and written atomically" =
  let folder = Filename.temp_dir "codex-library" "" in
  let path = Filename.concat folder "deep/beliefs.db" in
  let refused = function Codex.Refused _ -> true | _ -> false in
  fails refused (fun () -> Codex.with_snapshot path (fun _ -> ()));
  let kept =
    Codex.with_open path (fun db ->
        let kept = fact db "This stays" in
        (try
           Codex.transaction db (fun () ->
               ignore (fact db "This goes");
               Codex.transaction db (fun () -> ignore (Codex.forget db kept.id));
               failwith "stop")
         with Failure _ -> ());
        kept)
  in
  check "private" ((Unix.stat path).st_perm = 0o600);
  let listed = Codex.with_snapshot path (fun db -> Codex.list db ()) in
  check "one is left" (List.map (fun (b : Codex.belief) -> b.id) listed = [ kept.id ]);
  check "no other files" (Sys.readdir (Filename.dirname path) = [| "beliefs.db" |]);
  let db = Codex.open_ path in
  Codex.close db;
  fails refused (fun () -> ignore (Codex.list db ()));
  fails refused (fun () -> Codex.close db);
  Sys.remove path;
  Sys.rmdir (Filename.dirname path);
  Sys.rmdir folder

let%test_unit "a path with a NUL is refused, and no other file is made or read for it" =
  let refused = function Codex.Refused _ -> true | _ -> false in
  let folder = Filename.temp_dir "codex-library" "" in
  let path = Filename.concat folder "a" in
  fails refused (fun () -> Codex.open_ (path ^ "\000b"));
  check "nothing was made" (Sys.readdir folder = [||]);
  Codex.with_open path ignore;
  fails refused (fun () -> Codex.with_snapshot (path ^ "\000b") ignore);
  Sys.remove path;
  Sys.rmdir folder

let%test_unit "whoever waits for a lock lets the holder work [budget 3s: a lock held for a while]" =
  let folder = Filename.temp_dir "codex-library" "" in
  let path = Filename.concat folder "beliefs.db" in
  Codex.with_open path (fun holder ->
      let kept = fact holder "Tea is hot" in
      Codex.add_alias holder "tea" "chai";
      let is_held = Atomic.make false in
      let waiting =
        List.map
          (fun write ->
            Domain.spawn (fun () ->
                Codex.with_open path (fun db ->
                    while not (Atomic.get is_held) do Domain.cpu_relax () done;
                    write db)))
          [
            (fun db -> Codex.add_alias db "coffee" "java");
            (fun db -> ignore (Codex.remove_alias db "tea" "chai"));
            (fun db -> ignore (Codex.confirm db kept.id));
          ]
      in
      let start = Unix.gettimeofday () in
      Codex.transaction holder (fun () ->
          ignore (fact holder "Coffee is hot");
          Atomic.set is_held true;
          (* Collecting garbage needs every domain that runs OCaml code. *)
          while Unix.gettimeofday () -. start < 0.2 do
            ignore (Sys.opaque_identity (List.init 1000 string_of_int))
          done);
      check "the holder was not stopped" (Unix.gettimeofday () -. start < 1.5);
      List.iter Domain.join waiting;
      check "all have written" (List.length (Codex.aliases holder) = 1));
  Array.iter (fun name -> Sys.remove (Filename.concat folder name)) (Sys.readdir folder);
  Sys.rmdir folder

exception Timeout

let%test_unit "a signal handler may raise at any time [budget 5s: hundreds of timeouts]" =
  let db = Codex.open_ ":memory:" in
  let ids = List.init 20 (fun n -> (fact db (Printf.sprintf "Tea number %d is hot" n)).id) in
  let timer after = ignore (Unix.setitimer ITIMER_REAL { it_interval = 0.; it_value = after }) in
  let is_armed = ref false and interrupted = ref 0 in
  let before = Sys.signal Sys.sigalrm (Signal_handle (fun _ -> if !is_armed then (is_armed := false; raise Timeout))) in
  Fun.protect
    ~finally:(fun () ->
      timer 0.;
      Sys.set_signal Sys.sigalrm before)
    (fun () ->
      for round = 1 to 1500 do
        (try
           is_armed := true;
           timer (0.00001 +. Random.float 0.0002);
           ignore (Codex.confirm db (List.nth ids (round mod 20)));
           Codex.transaction db (fun () ->
               ignore (Codex.recall db "tea");
               Codex.transaction db (fun () -> ignore (Codex.confirm db (List.hd ids))));
           is_armed := false
         with Timeout -> incr interrupted);
        timer 0.;
        (* Whatever was interrupted, the next write finds the connection as it should be. *)
        ignore (Codex.confirm db (List.hd ids))
      done);
  check "often enough" (!interrupted > 100);
  Codex.close db

let%test_unit "nothing mistakes a caller's timeout for an answer [budget 10s: thousands of timeouts]" =
  (* Defined in a function, it has no module in its name. *)
  let exception Timeout in
  let db = Codex.open_ ":memory:" in
  for n = 1 to 100 do ignore (fact db (Printf.sprintf "Tea number %d is hot" n)) done;
  let batch prefix =
    List.init 30 (fun n -> Printf.sprintf {|{"claim":"%s %d","source":"explicit","category":"fact"}|} prefix n)
    |> String.concat ","
  in
  let calls =
    [
      ("recall", fun () -> ignore (Codex.recall db "hot tea number"));
      ("call_tool", fun () -> ignore (Codex.call_tool db ~name:"search_codex" {|{"query":"hot tea"}|}));
      ("undone write", fun () ->
        for _ = 1 to 20 do
          try Codex.transaction db (fun () -> ignore (Codex.confirm db 1); raise Exit) with Exit -> ()
        done);
      ("bad batch", fun () ->
        ignore (Codex.call_tool db ~name:"import_beliefs" ({|{"dryRun":true,"items":[|} ^ batch "Cup" ^ "]}")));
    ]
  in
  let raised = ref false in
  let timer after = ignore (Unix.setitimer ITIMER_REAL { it_interval = 0.; it_value = after }) in
  let is_armed = ref false in
  let before =
    Sys.signal Sys.sigalrm
      (Signal_handle (fun _ -> if !is_armed then (is_armed := false; raised := true; raise Timeout)))
  in
  let swallowed =
    Fun.protect
      ~finally:(fun () -> timer 0.; Sys.set_signal Sys.sigalrm before)
      (fun () ->
        List.concat_map
          (fun (name, call) ->
            let started = Unix.gettimeofday () in
            for _ = 1 to 5 do call () done;
            let usual = (Unix.gettimeofday () -. started) /. 5. in
            let missing = ref 0 and interrupted = ref 0 in
            for _ = 1 to 400 do
              raised := false;
              (try
                 is_armed := true;
                 timer (0.00001 +. Random.float usual);
                 call ();
                 if !raised then incr missing;
                 is_armed := false
               with Timeout -> incr interrupted);
              timer 0.
            done;
            check (name ^ " is interrupted often enough") (!interrupted + !missing > 40);
            if !missing > 0 then [ Printf.sprintf "%s: %d of %d" name !missing (!missing + !interrupted) ] else [])
          calls)
  in
  Codex.close db;
  check (String.concat ", " swallowed) (swallowed = [])
