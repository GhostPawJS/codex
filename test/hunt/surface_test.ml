(* The tools, the MCP server and the command line, given anything at all. *)

open Codex_engine
module Gen = Hunt.Prop.Gen
module Print = Hunt.Prop.Print

let forall = Hunt.Prop.forall

(* {1 Tools} *)

(** Values for a property: usually of its type, sometimes of another. *)
let gen_value (schema : Json_schema.t) =
  Gen.(
    let any = Text_test.gen_json in
    let fitting (schema : Json_schema.t) =
      match (Json_schema.choices schema, Json_schema.kind_name schema) with
      | (_ :: _ as values), _ -> oneof_list values
      | [], ("integer" | "number") ->
          map Json.number (oneof_list [ 0.; 1.; 2.; 3.; -1.; 0.5; 20.; 1e6; 1e18; 1e30; -1e30; 1.75e12 ])
      | [], "boolean" -> map Json.boolean bool
      | [], _ -> map Json.text (oneof [ Sample.claim; Sample.word; map Unicode.well_formed string ])
    in
    let typed =
      match schema.items with
      | Some items -> map (Json.list Fun.id) (list_size (int_range 0 4) (fitting items))
      | None -> fitting schema
    in
    oneof_weighted [ (9, typed); (1, any) ])

let gen_input (tool : Tools.t) =
  let field (name, schema) =
    let required = List.mem name tool.schema.required in
    Gen.(
      oneof_weighted
        [ ((if required then 19 else 2), map (fun value -> Some (name, value)) (gen_value schema));
          ((if required then 1 else 3), return None) ])
  in
  Gen.(map (fun fields -> Json.record (List.filter_map Fun.id fields)) (flatten_list (List.map field tool.schema.properties)))

let gen_request = Gen.(oneof_list Tools.all >>= fun tool -> map (fun input -> (tool, input)) (gen_input tool))
let print_request ((tool : Tools.t), input) = tool.name ^ " " ^ Json.print input

let is_result (json : Json.t) =
  let has name = not (Json.is_undefined (Json.get json name)) in
  let outcome = Json.to_text (Json.get json "outcome") in
  List.mem outcome [ "success"; "no_op"; "needs_clarification"; "error" ]
  && Json.is_true (Json.get json "ok") = (outcome = "success" || outcome = "no_op")
  && has "summary"
  && has (match outcome with "error" -> "error" | "needs_clarification" -> "clarification" | _ -> "data")

(** Every tool answers whatever it is given, and one that fails has changed nothing. *)
let%prop "tools answer everything [budget 5s: 4,000 calls]" =
  forall ~count:400 ~print:(Print.list print_request) Gen.(list_size (int_range 1 20) gen_request)
    (fun requests ->
      Sample.with_db (fun db ->
          Sample.add_all db [ "karo: prefers tea"; "deploys on friday"; "deploys on fridays"; "coffee"; "x1: 42" ];
          List.for_all
            (fun ((tool : Tools.t), input) ->
              let stored () = Model_test.stored db ~now:Sample.start in
              let before = stored () in
              let result = tool.run db input in
              let json = Tool.to_json result in
              (* As ever, a pair of one belief, and a limit that SQLite cannot hold, count as mistakes
                 of the program. *)
              let huge = Float.abs (Json.to_number (Json.get input "limit")) > 9e18 in
              let expected = huge || tool.name = "dismiss_proximity" && Codec.int_field input "beliefA" = Codec.int_field input "beliefB" in
              let system = match result.body with Failure { kind = "system"; _ } -> not expected | _ -> false in
              Hunt.Unit.check (print_request (tool, input) ^ " answers " ^ Json.print json) (not system);
              is_result json
              && Json.parse (Json.print json) = Json.parse (Json.print_pretty json)
              && (Tool.is_ok result || tool.read_only || stored () = before))
            requests
          && Model_test.is_sound db))

(* {1 MCP} *)

let gen_message =
  Gen.(
    let id = oneof_list Json.[ int 1; text "a"; null; number 1.5; boolean true; undefined ] in
    let name = oneof [ map (fun (t : Tools.t) -> Json.text t.name) (oneof_list Tools.all); Text_test.gen_json ] in
    let params =
      oneof
        [
          return Json.undefined; Text_test.gen_json;
          map2 (fun name arguments -> Json.record [ ("name", name); ("arguments", arguments) ]) name
            (oneof [ map snd gen_request; Text_test.gen_json ]);
          map
            (fun version ->
              Json.record
                [ ( "_meta",
                    Json.record
                      [ ("io.modelcontextprotocol/protocolVersion", version);
                        ("io.modelcontextprotocol/clientCapabilities", Json.record []) ] ) ])
            (oneof_list Json.[ text Mcp.latest; text "1999-01-01"; int 3 ]);
        ]
    in
    let method_ =
      oneof_list
        Json.[ text "initialize"; text "ping"; text "tools/list"; text "tools/call"; text "server/discover"; text "no"; int 1 ]
    in
    oneof_weighted
      [
        ( 9,
          map3 (fun id method_ params ->
              Json.record
                (List.filter (fun (_, value) -> not (Json.is_undefined value))
                   [ ("jsonrpc", Json.text "2.0"); ("id", id); ("method", method_); ("params", params) ]))
            id method_ params );
        (1, Text_test.gen_json);
      ])

let%prop "the server answers every request once, under its id [budget 5s: 10,000 messages]" =
  forall ~count:1000 ~print:Print.(list Json.print) Gen.(list_size (return 10) gen_message) (fun messages ->
      let server = Mcp.codex () in
      List.for_all
        (fun message ->
          let named reply = Json.get reply "id" = Json.get message "id" in
          let well_formed reply =
            Json.get reply "jsonrpc" = Json.text "2.0"
            && Json.has reply "id"
            && Json.has reply "result" <> Json.has reply "error"
          in
          match Mcp.handle server message with
          | Silent -> Json.is_object message && not (Json.has message "id")
          | Reply reply ->
              well_formed reply
              && (named reply || Json.to_int (Json.get (Json.get reply "error") "code") = -32600)
          | Call { finish; crash; _ } ->
              let answers = [ finish (Json.record []) ~is_error:false; finish Json.null ~is_error:true; crash "no" ] in
              List.for_all (fun reply -> well_formed reply && named reply) answers)
        messages)

(* {1 Arguments} *)

let gen_arguments =
  let some =
    List.concat_map (fun (c : Cli.command) -> c.path) Cli.commands
    @ [
        "--json"; "--quiet"; "--"; "-"; "--limit"; "3"; "--limit=x"; "--claim"; "-c"; "--no-fts"; "--fts";
        "--source"; "explicit"; "--category=fact"; "--topic"; ""; "--id"; "1"; "-1"; "1e30"; "--input"; "@@x";
        "--certainty"; "0.5"; "=" ; "--="; "--no-"; "tomorrow"; "--deferred-until"; "--dry-run"; "[1,2]";
      ]
  in
  Gen.(list_size (int_range 0 7) (oneof_weighted [ (9, oneof_list some); (1, string) ]))

let%prop "arguments are understood or explained [budget 2s: 5,000 lines for each command]" =
  forall ~count:5000 ~print:Print.(list string) gen_arguments (fun arguments ->
      List.for_all
        (fun (command : Cli.command) ->
          (* Reading a file is the one thing here that could leave this process. *)
          Cli.is_import command
          ||
          match Args.parse arguments (Cli.spec command) with
          | values -> List.for_all (fun (key, _) -> List.mem_assoc key command.tool.schema.properties) values
          | exception Opening.Refused { message; exit } -> exit = 2 && message <> "")
        Cli.commands)

let%prop "a value given with = or as the next word is the same" =
  forall ~print:Print.(pair string string)
    Gen.(pair (oneof_list [ "claim"; "topic"; "provenance" ]) (oneof [ Sample.claim; string ]))
    (fun (name, value) ->
      let command = List.find (fun (c : Cli.command) -> c.path = [ "belief"; "add" ]) Cli.commands in
      let parse arguments = Args.parse arguments (Cli.spec command) in
      Args.looks_like_flag value
      || parse [ "--" ^ name; value ] = parse [ "--" ^ name ^ "=" ^ value ])
