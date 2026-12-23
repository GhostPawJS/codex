(* Places that ordinary use hardly ever reaches: foreign data, odd paths, odd zones, odd numbers. *)

open Codex_engine

let check = Hunt.Unit.check
let start = Sample.start

let refusal run =
  match run () with _ -> "nothing was refused" | exception error -> Fault.message error

(* {1 Numbers} *)

let%test_unit "exp and log at the ends of their range" =
  let same name got expected =
    check (Printf.sprintf "%s: %h, not %h" name got expected)
      (Int64.equal (Int64.bits_of_float got) (Int64.bits_of_float expected) || (got <> got && expected <> expected))
  in
  let inf = Float.infinity in
  List.iter
    (fun (x, expected) -> same (Printf.sprintf "exp %h" x) (Num.exp x) expected)
    [ (inf, inf); (-.inf, 0.); (Float.nan, Float.nan); (1e4, inf); (-1e4, 0.); (0., 1.); (-0., 1.); (1e-300, 1.) ];
  List.iter
    (fun (x, expected) -> same (Printf.sprintf "log %h" x) (Num.log x) expected)
    [ (0., -.inf); (-0., -.inf); (-1., Float.nan); (inf, inf); (Float.nan, Float.nan); (1., 0.) ];
  (* Powers of two are exact multiples, down to the smallest number there is. *)
  List.iter
    (fun power ->
      let exact = float_of_int power *. Float.log 2. in
      check (string_of_int power) (Float.abs (Num.log (Num.pow2 power) -. exact) < 1e-12 *. Float.abs exact))
    [ 1; -1; 1000; -1022; -1074 ]

(* {1 Paths and files} *)

let%test_unit "paths are normalized without looking at the disk" =
  List.iter
    (fun (path, expected) -> Hunt.Unit.check_eq path ~expected ~got:(Host.normalize path))
    [
      ("/a//b/./c/../d/", "/a/b/d"); ("/../../a", "/a"); ("a/../..", ".."); ("../../a", "../../a");
      ("", "."); ("./", "."); ("/", "/"); ("a/..", ".");
    ];
  List.iter
    (fun (path, expected) -> Hunt.Unit.check_eq path ~expected ~got:(Host.dirname path))
    [ ("/a/b", "/a"); ("/a", "/"); ("a", "."); ("a//b//", "a"); ("/", "/"); ("", ".") ];
  check "joined" (Host.join "" "a/../b" = "b" && Host.join "/x" "../y" = "/y")

let in_folder run =
  let folder = Filename.temp_dir "codex-corners" "" in
  let rec remove path =
    if (Unix.lstat path).st_kind = S_DIR then (
      Array.iter (fun name -> remove (Filename.concat path name)) (Sys.readdir path);
      Sys.rmdir path)
    else Sys.remove path
  in
  Fun.protect ~finally:(fun () -> remove folder) (fun () -> run folder)

let%test_unit "a file that cannot be made is explained" =
  in_folder (fun folder ->
      let ( / ) = Filename.concat in
      let refused path expected =
        let message = refusal (fun () -> Host.create_private path) in
        check message (Text.starts_with message (expected ^ ", open '") || message = "nothing was refused" && expected = "")
      in
      refused (folder / "none/x.db") "ENOENT: no such file or directory";
      refused (folder / String.make 400 'x') "ENAMETOOLONG: name too long";
      refused (folder / "file") "";
      refused (folder / "file") "";
      refused (folder / "file/x.db") "ENOTDIR: not a directory";
      Unix.symlink (folder / "loop") (folder / "loop");
      refused (folder / "loop/x.db") "ELOOP: too many symbolic links encountered";
      if Unix.getuid () <> 0 then (
        Unix.mkdir (folder / "closed") 0o500;
        refused (folder / "closed/x.db") "EACCES: permission denied");
      check "folders on the way" (Host.make_directory (folder / "a/b/c") = None && Host.kind (folder / "a/b/c") = 2);
      check "in the way" (Host.make_directory (folder / "file/b/c") = Some "ENOTDIR"))

let%test_unit "the user's folder is known without HOME" =
  Hunt.Unit.check_eq "home" ~expected:(Unix.getpwuid (Unix.getuid ())).pw_dir ~got:(Host.user_home ())

(* {1 Schemas that callers bring} *)

let%test_unit "a schema supplied as JSON checks what it says" =
  let schema =
    Json_schema.of_json
      (Json.parse
         {|{"type":"object","description":"d","required":["id"],"properties":{
              "id":{"type":["integer","null"]},
              "tags":{"type":"array","items":{"type":"string"}},
              "size":{"enum":[1,"big"]},
              "rate":{"type":"number"},
              "odd":{"type":"unheard-of"},
              "either":{"oneOf":[{"type":"string"},{"type":"boolean"}]}}}|})
  in
  List.iter
    (fun (input, is_valid) ->
      check input (List.is_empty (Json_schema.validate schema (Json.parse input)) = is_valid))
    [
      ({|{"id":1}|}, true); ({|{"id":null}|}, true); ({|{"id":1.5}|}, false); ({|{}|}, false); ({|[]|}, false);
      ({|{"id":1,"tags":["a"]}|}, true); ({|{"id":1,"tags":["a",2]}|}, false);
      ({|{"id":1,"size":"big"}|}, true); ({|{"id":1,"size":2}|}, false);
      ({|{"id":1,"rate":0.5}|}, true); ({|{"id":1,"rate":"x"}|}, false);
      ({|{"id":1,"odd":1}|}, false);
      ({|{"id":1,"either":true}|}, true); ({|{"id":1,"either":1}|}, false);
    ]

let%test_unit "JSON of the wrong kind reads as nothing" =
  let text = Json.text "a" and one = Json.number 1. in
  check "text" (Json.to_text one = "" && Json.to_text text = "a");
  check "number" (Float.is_nan (Json.to_number text) && Json.to_int text = 0);
  check "fields" (Json.fields one = [] && Json.items one = [] && not (Json.has one "a"));
  check "truth"
    (List.for_all Json.is_truthy [ text; one; Json.list Fun.id [] ]
    && not (List.exists Json.is_truthy [ Json.null; Json.number 0.; Json.number Float.nan; Json.text "" ]));
  (* Like in JavaScript, whole numbers come first, in order, and the last of equal keys counts. *)
  Hunt.Unit.check_eq "keys" ~expected:{|{"2":0,"10":0,"b":2,"a":0,"4294967295":0,"01":0}|}
    ~got:(Json.print (Json.parse {|{"b":1,"10":0,"a":0,"2":0,"b":2,"4294967295":0,"01":0}|}));
  let many = String.concat "," (List.init 40 (fun i -> Printf.sprintf {|"k%d":%d|} (i mod 30) i)) in
  let read = Json.fields (Json.parse ("{" ^ many ^ "}")) in
  check "many keys" (List.length read = 30 && List.assoc "k3" read = Json.number 33. && fst (List.hd read) = "k0");
  Hunt.Unit.check_eq "half a pair" ~expected:"\u{fffd}x\u{1f642}"
    ~got:(Unicode.well_formed (Json.to_text (Json.parse {|"\ud83dx\ud83d\ude42"|})));
  check "a broken pair" (match Json.parse {|"\ud83d\uzz00"|} with _ -> false | exception _ -> true)

(* {1 Time zones} *)

let zone name time =
  let before = Sys.getenv_opt "TZ" in
  Unix.putenv "TZ" name;
  Fun.protect
    ~finally:(fun () -> Unix.putenv "TZ" (Option.value before ~default:""))
    (fun () -> Zone.name time)

let%test_unit "zones are named as in JavaScript" =
  let summer = 1_751_328_000_000. and winter = 1_736_000_000_000. in
  List.iter
    (fun (name, time, expected) -> Hunt.Unit.check_eq name ~expected ~got:(zone name time))
    [
      ("Europe/Berlin", summer, "GMT+2"); (":Europe/Berlin", winter, "GMT+1"); ("Asia/Kolkata", summer, "GMT+5:30");
      ("America/New_York", summer, "EDT"); ("America/Adak", winter, "HAST"); ("America/Adak", summer, "HADT");
      ("Pacific/Honolulu", winter, "HST"); ("America/Hermosillo", summer, "GMT-7"); ("America/Denver", summer, "MDT");
      ("Antarctica/Troll", winter, "GMT"); ("Etc/UTC", summer, "UTC"); ("Africa/Abidjan", summer, "GMT");
    ];
  check "nothing is missing" (not (Zone.is_missing ()))

(* {1 Beliefs that other programs left} *)

let fill db claims = List.iter (fun claim -> ignore (Sample.add db claim)) claims
let ids (hits : Recall.hit list) = List.map (fun (hit : Recall.hit) -> hit.belief.id) hits

let%test_unit "common words alone list the best three by rank" =
  Sample.with_db (fun db ->
      fill db (List.init 25 (fun i -> Printf.sprintf "karo likes item%d" i));
      fill db [ "karo: likes karo"; "nobody" ];
      let outcome = Recall.search db "karo" Recall.defaults ~now:start in
      check "common" (outcome.common_only && List.length outcome.hits = 3);
      check "led by the entity" (List.hd (ids outcome.hits) = 26))

let%test_unit "damaged and foreign embeddings neither hide nor break anything" =
  Sample.with_db (fun db ->
      fill db [ "tea is hot"; "tea is hot now"; "coffee is black" ];
      let embed id value = Db.exec db (Printf.sprintf "UPDATE beliefs SET embedding = %s WHERE id = %d" value id) in
      let near ?(id = 1) () =
        List.map (fun (n : Proximity.near) -> n.belief.id) (Proximity.list db id ~limit:9 ~threshold:0.5 ~now:start)
      in
      check "near" (near () = [ 2 ] && near () = [ 2 ]);
      embed 2 "x''";
      check "empty" (near () = [] && near () = [] && near ~id:2 () = [ 1 ]);
      embed 2 "x'0000803f0000803f'";
      embed 3 "x'0000803f00000040'";
      check "of another model" (near ~id:2 () = [ 3 ] && near ~id:2 () = [ 3 ] && near ~id:2 () = [ 3 ]);
      check "searched" (List.sort compare (ids (Recall.search db "tea" Recall.defaults ~now:start).hits) = [ 1; 2 ]);
      embed 2 "x''";
      check "compared by claim"
        (List.map (fun (p : Review.pair) -> (p.a, p.b)) (Review.duplicates db ~cross_entity:true ~limit:9 ~now:start)
        = [ (1, 2) ]))

let%test_unit "supersession without a reason is read from its shape" =
  Sample.with_db (fun db ->
      fill db [ "one"; "two"; "three"; "four"; "five" ];
      Db.exec db "UPDATE beliefs SET superseded_by = 1 WHERE id = 1";
      Db.exec db "UPDATE beliefs SET superseded_by = 5 WHERE id IN (2, 3)";
      Db.exec db "UPDATE beliefs SET superseded_by = 3 WHERE id = 4";
      let kinds = List.map (fun (e : Review.entry) -> (e.id, e.kind)) (Review.log db ~limit:9.) in
      check "kinds"
        (List.sort compare kinds
        = [ (1, "forgotten"); (2, "merged"); (3, "merged"); (4, "revised"); (5, "remembered") ]);
      check "high" ((Review.trends db).revised_high_certainty = 1))

let%test_unit "origins of older databases are read" =
  let origins = Belief.parse_origins in
  check "from the latest" (origins ~provenance:(Some "chat") None = [ "chat" ]);
  check "from nothing" (origins ~provenance:None (Some "") = []);
  check "from the list" (origins ~provenance:None (Some {|["a","b"]|}) = [ "a"; "b" ])

let%test_unit "a search index that vanished counts as outdated" =
  Sample.with_db (fun db ->
      fill db [ "tea" ];
      check "current" (Schema.is_current db);
      Db.exec db "DROP TABLE beliefs_fts";
      check "outdated" (not (Schema.is_current db));
      Schema.ensure db;
      check "repaired" (Schema.is_current db && ids (Recall.search db "tea" Recall.defaults ~now:start).hits = [ 1 ]))

(* {1 Errors} *)

let%test_unit "errors have a class, a code and a message" =
  List.iter
    (fun (code, name, title) ->
      let error = Fault.Codex (code, "why") in
      check name (Fault.code error = Some code && Fault.code_name code = name);
      Hunt.Unit.check_eq name ~expected:(title ^ ": why") ~got:(Printexc.to_string error))
    [
      (Conflict, "conflict", "CodexConflictError"); (Invariant, "invariant", "CodexInvariantError");
      (Not_found, "not_found", "CodexNotFoundError"); (State, "state", "CodexStateError");
      (Validation, "validation", "CodexValidationError");
    ];
  check "of the runtime" (Fault.message Stack_overflow = "Maximum call stack size exceeded");
  check "of others" (Fault.message (Failure "x") = {|Failure("x")|} && Fault.code (Failure "x") = None)
