(* The compiled program, started, interrupted and crowded as users do. *)

open Hunt.System

let cli = "../../bin/main.exe"
let codex ?(db = "codex.db") arguments = (cli :: arguments) @ [ "--db"; db ]
let add ?db claim = codex ?db [ "belief"; "add"; claim; "--source"; "explicit"; "--category"; "fact"; "-q" ]

let beliefs sb =
  let open Codex_engine in
  let db = Db.open_read (Filename.concat (dir sb) "codex.db") in
  let ids = Db.all db "SELECT id FROM beliefs ORDER BY id" [] (fun row -> Db.int row 0) in
  Db.exec db "PRAGMA query_only=ON";
  let sound = Db.one db "PRAGMA integrity_check" [] (fun row -> Db.text row 0) in
  Db.close db;
  check "the file is sound" (sound = Some "ok");
  ids

let%system "killed in the middle of writes, the file stays whole and every answer was true" =
 fun sb ->
  ignore (succeed sb (codex [ "migrate" ]));
  let writer = spawn sb ~input:Pipe (codex [ "mcp" ]) in
  let call id method_ params =
    send writer (Printf.sprintf {|{"jsonrpc":"2.0","id":%d,"method":"%s","params":%s}|} id method_ params ^ "\n")
  in
  call 0 "initialize" "{}";
  for i = 1 to 400 do
    call i "tools/call"
      (Printf.sprintf
         {|{"name":"remember_belief","arguments":{"claim":"claim number %d","source":"explicit","category":"fact"}}|} i)
  done;
  wait_output writer ~timeout:60. {|"id":60,|};
  signal writer Sys.sigkill;
  ignore (wait_exit writer ~timeout:60. ());
  let confirmed = List.length (String.split_on_char '\n' (output writer)) - 2 in
  let kept = List.length (beliefs sb) in
  check (Printf.sprintf "%d were confirmed, %d are there" confirmed kept) (kept >= confirmed && kept <= confirmed + 1);
  ignore (succeed sb (add "afterwards"))

let%system "a crowd of writers and readers on a new file" =
 fun sb ->
  let programs =
    List.init 24 (fun i ->
        spawn sb (if i mod 4 = 3 then codex [ "search"; "claim"; "-q" ] else add (Printf.sprintf "claim %d" i)))
  in
  let codes = List.map (fun p -> (p, wait_exit p ~timeout:60. ())) programs in
  List.iteri
    (fun i (p, status) ->
      let reader = i mod 4 = 3 in
      (* A reader may come before there is anything to read. *)
      check (output p) (status = Unix.WEXITED 0 || (reader && status = Unix.WEXITED 3 && contains (output p) "not found")
                        || (reader && contains (output p) "migrate")))
    codes;
  check "all claims are there" (List.length (beliefs sb) = 18)

let%system "the same claim from everyone is one belief" =
 fun sb ->
  let programs = List.init 20 (fun _ -> spawn sb (add "the same claim")) in
  List.iter (fun p -> check (output p) (wait_exit p ~timeout:60. () = Unix.WEXITED 0)) programs;
  check "one" (beliefs sb = [ 1 ])

let%system "a read changes nothing, not even in a folder that forbids it" =
 fun sb ->
  let db = "folder/codex.db" and folder = Filename.concat (dir sb) "folder" in
  ignore (succeed sb (add ~db "karo: prefers tea"));
  let before = (Sys.readdir folder, Digest.file (Filename.concat folder "codex.db")) in
  Unix.chmod folder 0o555;
  Fun.protect ~finally:(fun () -> Unix.chmod folder 0o755) (fun () ->
      check "found" (contains (succeed sb (codex ~db [ "search"; "tea" ])) "karo"));
  check "unchanged" ((Sys.readdir folder, Digest.file (Filename.concat folder "codex.db")) = before)

let%system "what is no database is refused and left alone" =
 fun sb ->
  let text = String.concat "" (List.init 300 (fun _ -> "not a database. ")) in
  write sb "codex.db" text;
  check "read" (contains (refuse sb (codex [ "search"; "tea" ])) "not a database");
  check "write" (contains (refuse sb (add "tea")) "not a database");
  check "untouched" (read sb "codex.db" = text)

let%system "a full reader that goes away does not matter" =
 fun sb ->
  for i = 1 to 3 do
    ignore (succeed sb (add (Printf.sprintf "claim %d" i)))
  done;
  let result = run_cmd sb [ "sh"; "-c"; Filename.concat (Sys.getcwd ()) cli ^ " tools --json 2>&1 | head -c 10" ] in
  check result.output (result.status = Unix.WEXITED 0 && String.length result.output = 10)

let%system "closed streams harm neither the work nor the database" =
 fun sb ->
  let program = Filename.concat (Sys.getcwd ()) cli in
  let run command = run_cmd sb [ "sh"; "-c"; Printf.sprintf command program ] in
  let add = run "%s belief add 'karo: prefers tea' --source explicit --category fact --db codex.db <&- >&- 2>&-" in
  check add.output (add.status = Unix.WEXITED 0 && add.output = "");
  let search = run "%s search tea --db codex.db" in
  check search.output (search.status = Unix.WEXITED 0 && contains search.output "karo: prefers tea")

let%system "days pass" =
 fun sb ->
  let at day = run_cmd sb ~at_time:day in
  let ok (result : result) = check result.output (result.status = Unix.WEXITED 0); result.output in
  ignore (ok (at "2026-01-01" (add "karo: prefers tea")));
  check "fresh" (not (contains (ok (at "2026-01-02" (codex [ "review"; "flags" ]))) "single_evidence"));
  check "a week later" (contains (ok (at "2026-01-09" (codex [ "review"; "flags"; "--json" ]))) "single_evidence");
  check "a year later" (contains (ok (at "2027-01-02" (codex [ "review"; "flags"; "--json" ]))) "stale");
  ignore (ok (at "2027-01-02" (codex [ "belief"; "defer"; "1"; "--deferred-until"; "+3d" ])));
  check "deferred" (not (contains (ok (at "2027-01-04" (codex [ "review"; "flags"; "--json" ]))) "stale"));
  check "due again" (contains (ok (at "2028-06-06" (codex [ "review"; "flags"; "--json" ]))) "stale")

let%system "a person in a terminal is not kept waiting for input" =
 fun sb ->
  let p = spawn sb ~input:Terminal (codex [ "belief"; "add" ]) in
  check "it ends by itself" (wait_exit p ~timeout:5. () = Unix.WEXITED 2);
  check (output p) (contains (output p) "Missing required argument")

(** The fastest of some runs, as other programs slow this one down but never speed it up. *)
let fastest run =
  let time () =
    let start = Unix.gettimeofday () in
    ignore (run ());
    (Unix.gettimeofday () -. start) *. 1000.
  in
  List.fold_left min infinity (List.init 15 (fun _ -> time ()))

let%system "it starts at once" =
 fun sb ->
  ignore (succeed sb (add "karo: prefers tea"));
  let version = fastest (fun () -> succeed sb [ cli; "--version" ]) in
  let search = fastest (fun () -> succeed sb (codex [ "search"; "tea" ])) in
  check (Printf.sprintf "%.1f ms, %.1f ms" version search) (version < 60. && search < 80.)

(* Hunt's own pipes block, so these tests bring theirs. *)
let nonblocking_run sb arguments ~use =
  let input, feed = Unix.pipe ~cloexec:true () and drain, output = Unix.pipe ~cloexec:true () in
  Unix.set_nonblock input;
  Unix.set_nonblock output;
  let errors = Unix.openfile (Filename.concat (dir sb) "errors") [ O_WRONLY; O_CREAT; O_TRUNC ] 0o600 in
  let db = Filename.concat (dir sb) "codex.db" in
  let command = Array.of_list (codex ~db arguments) in
  let pid = Unix.create_process command.(0) command input output errors in
  List.iter Unix.close [ input; output; errors ];
  let text = use feed (Unix.in_channel_of_descr drain) in
  let rec wait () =
    match Unix.waitpid [] pid with
    | _, status -> status
    | exception Unix.Unix_error (EINTR, _, _) -> wait ()
  in
  let status = wait () in
  check (read sb "errors") (status = Unix.WEXITED 0);
  text

let write_all fd text = ignore (Unix.write_substring fd text 0 (String.length text))

let%system "streams that do not block are waited for" =
 fun sb ->
  let initialize = {|{"jsonrpc":"2.0","id":1,"method":"initialize"}|} ^ "\n" in
  let reply =
    nonblocking_run sb [ "mcp" ] ~use:(fun feed drain ->
        Unix.sleepf 0.2;
        write_all feed (String.sub initialize 0 10);
        Unix.sleepf 0.1;
        write_all feed (String.sub initialize 10 (String.length initialize - 10));
        let line = input_line drain in
        Unix.close feed;
        line)
  in
  check reply (contains reply {|"id":1|});
  let added =
    nonblocking_run sb [ "belief"; "add"; "-" ] ~use:(fun feed drain ->
        Unix.sleepf 0.2;
        write_all feed {|{"claim":"karo: prefers tea","source":"explicit","category":"fact"}|};
        Unix.close feed;
        In_channel.input_all drain)
  in
  check added (contains added "karo");
  (* Far more output than a pipe holds, for a reader that takes its time. *)
  let help =
    nonblocking_run sb [ "tools"; "--json" ] ~use:(fun feed drain ->
        Unix.close feed;
        Unix.sleepf 0.2;
        In_channel.input_all drain)
  in
  check "all of it" (help = succeed sb (codex [ "tools"; "--json" ]))

let%system "a terminal shows the same text as a pipe" =
 fun sb ->
  ignore (succeed sb (add "karo: prefers tea"));
  let piped = succeed sb (codex [ "search"; "tea" ]) in
  let p = spawn sb ~input:Terminal (codex [ "search"; "tea" ]) in
  check "exit" (wait_exit p ~timeout:60. () = Unix.WEXITED 0);
  check (output p) (String.trim (output p) = String.trim piped)

(** Runs a command whose [what] nobody reads any more; [use] gets the other end of its input. *)
let deaf_run sb what arguments ~use =
  let unread, broken = Unix.pipe ~cloexec:true () and input, feed = Unix.pipe ~cloexec:true () in
  let null = Unix.openfile "/dev/null" [ O_RDWR; O_CLOEXEC ] 0 in
  Unix.close unread;
  let command = Array.of_list (codex ~db:(Filename.concat (dir sb) "codex.db") arguments) in
  let output, errors = match what with `Output -> (broken, null) | `Errors -> (null, broken) in
  let pid = Unix.create_process command.(0) command input output errors in
  List.iter Unix.close [ input; broken; null ];
  use feed;
  let rec wait left =
    match Unix.waitpid [ WNOHANG ] pid with
    | 0, _ when left > 0 ->
        Unix.sleepf 0.05;
        wait (left - 1)
    | 0, _ ->
        Unix.kill pid Sys.sigkill;
        ignore (Unix.waitpid [] pid);
        Unix.WSIGNALED Sys.sigkill
    | _, status -> status
    | exception Unix.Unix_error (EINTR, _, _) -> wait left
  in
  let status = wait 1200 in
  Unix.close feed;
  status

let%system "a write is done although nobody reads what is said about it" =
 fun sb ->
  ignore (succeed sb (add "karo: prefers tea"));
  check "retired" (deaf_run sb `Errors [ "belief"; "retire"; "1" ] ~use:ignore = Unix.WEXITED 0);
  check "gone" (beliefs sb = [])

let%system "a server that nobody listens to ends, although its input goes on" =
 fun sb ->
  ignore (succeed sb (codex [ "migrate" ]));
  let ask feed = write_all feed ({|{"jsonrpc":"2.0","id":1,"method":"tools/list"}|} ^ "\n") in
  check "ended" (deaf_run sb `Output [ "mcp" ] ~use:ask = Unix.WEXITED 1)

let%system "a file that may not grow is an error, not the end" =
 fun sb ->
  ignore (succeed sb (add "karo: prefers tea"));
  let items = String.concat "\n" (List.init 3000 (fun i -> Printf.sprintf {|{"claim":"claim number %d","source":"explicit","category":"fact"}|} i)) in
  write sb "items.jsonl" items;
  let limited = Printf.sprintf "ulimit -f 1000; %s belief import @items.jsonl --db codex.db" (Filename.concat (Sys.getcwd ()) cli) in
  let result = run_cmd sb [ "sh"; "-c"; limited ] in
  check result.output (result.status = Unix.WEXITED 1 && contains result.output "disk");
  check "nothing of it is there" (beliefs sb = [ 1 ])
