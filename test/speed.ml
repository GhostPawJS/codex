(* The native side of parity/speed.mjs: runs one named operation per line of input, [name number],
   on the database its argument names, and answers with its CPU and wall time in milliseconds. *)
open Codex_engine

let fact claim : Remember.input =
  {
    claim;
    source = Explicit;
    category = Fact;
    certainty = None;
    provenance = None;
    topic = None;
    allow_duplicate = false;
  }

let input fields = Json.record (List.map (fun (name, value) -> (name, Json.text value)) fields)

let request =
  {|{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"search_codex","arguments":{"query":"jasmine tea"},"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}}}}|}

let operations path db =
  let now = Clock.now in
  let recall query _ = ignore (Recall.search db query Recall.defaults ~now:(now ())) in
  let tool (tool : Tools.t) fields _ = ignore (Tool.to_json (tool.run db (input fields))) in
  let near db ids = List.iter (fun id -> ignore (Proximity.near db id ~now:(now ()))) ids in
  let other = Db.open_write path in
  Db.exec other "PRAGMA synchronous=OFF";
  let write_elsewhere () = Db.exec other "UPDATE beliefs SET evidence = evidence + 1 WHERE id = 9" in
  let known =
    lazy
      (Option.get
         (Db.one db "SELECT claim FROM beliefs WHERE id = (SELECT MAX(id) / 2 FROM beliefs)" []
            (fun row -> Db.text row (Db.col 0 "claim"))))
  in
  let server = Mcp.codex () in
  let call name arguments =
    let tool = List.find (fun (tool : Tools.t) -> tool.name = name) Tools.all in
    let result = tool.run db arguments in
    (Tool.to_json result, not (Tool.is_ok result))
  in
  [
    ( "write.remember",
      fun i ->
        ignore
          (Remember.run db
             (fact (Printf.sprintf "Mira schedules project iteration %d with jasmine tea" i))
             ~proximity:true ~now:(now ())) );
    ("read.recall", recall "jasmine tea");
    ("search_codex", tool Tools.search_codex [ ("query", "jasmine tea") ]);
    ( "inspect_codex_item",
      fun _ ->
        ignore
          (Tool.to_json
             (Tools.inspect_codex_item.run db (Json.record [ ("beliefId", Json.int 5000) ]))) );
    ("review_codex", tool Tools.review_codex [ ("view", "status") ]);
    ( "MCP tools/call",
      fun _ ->
        match Mcp.handle server (Json.parse request) with
        | Call { tool; input; finish; _ } ->
            let result, is_error = call tool input in
            ignore (Json.print (finish result ~is_error))
        | _ -> failwith "the request was not understood" );
    ("recall, one word", recall "solar");
    ("recall, no match", recall "zebra quantum");
    ("recall, ten words", recall "who schedules database backups and release planning every 12 days");
    ("getBeliefDetail", fun _ -> ignore (Review.detail db 77 ~now:(now ())));
    ("listLog", fun _ -> ignore (Review.log db ~limit:Review.default_limit));
    ("listFlags", fun _ -> ignore (Review.flags db ~now:(now ())));
    ("getStatus", fun _ -> ignore (Review.status db ~by_prefix:false ~now:(now ())));
    ("getTrends", fun _ -> ignore (Review.trends db));
    ( "new connection, 3 × near",
      fun _ ->
        let fresh = Db.open_write path in
        near fresh [ 5; 6; 7 ];
        Db.close fresh );
    ( "foreign write, 1 × near",
      fun _ ->
        write_elsewhere ();
        near db [ 5 ] );
    ( "foreign write, 3 × near",
      fun _ ->
        write_elsewhere ();
        near db [ 5; 6; 7 ] );
    ( "duplicates",
      fun _ -> ignore (Review.duplicates db ~cross_entity:true ~limit:20 ~now:(now ())) );
    ("confirmBelief", fun i -> ignore (Revise.confirm db (100 + i) ~provenance:None ~now:(now ())));
    ( "forgetBelief",
      fun i -> ignore (Revise.forget db (500 + i) ~successor:None ~provenance:None ~now:(now ())) );
    ( "correctBelief",
      fun i ->
        ignore
          (Revise.correct db (1000 + i)
             {
               claim = Printf.sprintf "Corrected claim %d about solar power" i;
               source = None;
               category = None;
               certainty = None;
               provenance = None;
               topic = None;
             }
             ~proximity:true ~now:(now ())) );
    ( "remember a known claim",
      fun _ ->
        ignore
          (Remember.run db (fact (Lazy.force known)) ~proximity:true ~now:(now ())) );
    ( "import of 500",
      fun i ->
        let items = List.init 500 (fun k -> Printf.sprintf "Batch %d holds item %d for Aya" i k) in
        ignore (Import.run db items ~decode:fact ~dry_run:false ~now:(now ())) );
    ("initCodexTables", fun _ -> Schema.ensure db);
  ]

let () =
  let db = Db.open_write Sys.argv.(1) in
  (* The cache is that of Codex.open_; not waiting for the disk leaves its moods out. *)
  Db.exec db "PRAGMA journal_mode=WAL; PRAGMA cache_size=-32000; PRAGMA synchronous=OFF";
  let operations = operations Sys.argv.(1) db in
  try
    while true do
      let line = input_line stdin in
      let at = String.rindex line ' ' in
      let run = List.assoc (String.sub line 0 at) operations in
      let number = int_of_string (String.sub line (at + 1) (String.length line - at - 1)) in
      let cpu = Sys.time () and wall = Unix.gettimeofday () in
      run number;
      let wall = Unix.gettimeofday () -. wall in
      Printf.printf "%f %f\n%!" ((Sys.time () -. cpu) *. 1000.) (wall *. 1000.)
    done
  with End_of_file -> Db.close db
