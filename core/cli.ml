(** The [ghostpaw-codex] command line. Pure control flow: all effects go through {!Host}. *)

let bin = "ghostpaw-codex"
let about = "Local belief and memory engine"

type outcome = Exit of int | Serve_mcp of string option

(* {1 Command tree} *)

type command = {
  tool : Tools.t;
  path : string list;
  action : string option;  (** fixed revision verb *)
  positionals : string list;
  flags : string list option;  (** restricts the tool's properties *)
}

let commands =
  let command ?action ?flags tool path positionals = { tool; path; action; positionals; flags } in
  let revise action positionals flags =
    command Tools.revise_belief [ "belief"; action ] positionals ~action ~flags
  in
  let origin = [ "provenance" ] in
  let show path = command Tools.inspect_codex_item path [ "beliefId" ] in
  [
    command Tools.search_codex [ "search" ] [ "query" ];
    command Tools.review_codex [ "review" ] [ "view" ];
    show [ "belief"; "show" ];
    command Tools.remember_belief [ "belief"; "add" ] [ "claim" ];
    revise "confirm" [ "beliefId" ] ("beliefId" :: origin);
    revise "correct" [ "beliefId" ]
      [ "beliefId"; "claim"; "source"; "category"; "certainty"; "provenance"; "topic" ];
    revise "merge" [ "beliefIds" ]
      [
        "beliefIds";
        "claim";
        "successorId";
        "source";
        "category";
        "topic";
        "certainty";
        "provenance";
      ];
    revise "forget" [ "beliefId" ] ("beliefId" :: "successorId" :: origin);
    revise "defer" [ "beliefId" ] ("beliefId" :: "deferredUntil" :: origin);
    command Tools.retire_belief [ "belief"; "retire" ] [ "beliefId" ];
    command Tools.dismiss_proximity [ "proximity"; "dismiss" ] [ "beliefA"; "beliefB" ];
    command Tools.import_beliefs [ "belief"; "import" ] [ "input" ];
    show [ "show" ];
    show [ "get" ];
  ]

let path_name command = Text.concat " " command.path
let is_show command = command.tool.name = "inspect_codex_item"
let is_import command = command.tool.name = "import_beliefs"

let date_parser flag ~past text =
  let now = Clock.now () in
  match Dates.resolve text ~today:now with
  | time ->
      if past || time > now then Json.number time
      else Opening.refuse 2 ("--" ^ flag ^ " must be in the future.")
  | exception Dates.Invalid text -> Opening.refuse 2 (Dates.complain ~flag text)

let argument command ~positional (key, (schema : Json_schema.t)) : Args.argument =
  let kind_of name : Args.kind =
    match name with
    | "string" -> String
    | "number" -> Number
    | "integer" -> Integer
    | "boolean" -> Boolean
    | _ -> Any
  in
  let is_array = Json_schema.kinds schema = [ "array" ] in
  let item = match schema.items with Some items when is_array -> items | _ -> schema in
  let item_name = match Json_schema.kind_name item with "" -> "string" | name -> name in
  let parse =
    match (command.tool.name, key) with
    | "review_codex", "now" -> Some (date_parser "now" ~past:true)
    | "revise_belief", "deferredUntil" -> Some (date_parser "deferred-until" ~past:false)
    | _ -> None
  in
  let shown =
    if parse <> None then "string" else if is_array && not positional then "array" else item_name
  in
  let required = List.mem key command.tool.schema.required in
  {
    name = (if positional then key else Args.kebab key);
    key;
    short = (if key = "claim" then Some "c" else None);
    kind = kind_of item_name;
    shown;
    repeated = is_array || (positional && is_show command);
    description =
      Option.value schema.description ~default:""
      ^ if required && not positional then " (required)" else "";
    enum = List.map Json.display (Json_schema.choices schema);
    file = is_import command && key = "input";
    parse;
  }

let spec command : Args.spec =
  let properties = command.tool.schema.properties in
  let property key = (key, List.assoc key properties) in
  let offered (key, _) =
    (not (command.action <> None && key = "action"))
    && match command.flags with None -> true | Some flags -> List.mem key flags
  in
  {
    command = bin ^ " " ^ path_name command;
    about =
      (match command.action with
      | Some action -> Text.capitalize action ^ " a belief."
      | None ->
          command.tool.description
          ^ (if command.path = [ "search" ] then
               " JSON hits are in data.results (top-level fields include ok, summary and data). \
                Leading query tokens matching the entity before a claim colon rank first, \
                including with --prefix; --fts ranking is unchanged."
             else "")
          ^
          if is_show command then " Exit 3 if any id is missing. Results retain request order."
          else "");
    positionals =
      List.map (fun key -> argument command ~positional:true (property key)) command.positionals;
    flags = List.map (argument command ~positional:false) (List.filter offered properties);
  }

(* {1 Output} *)

type io = { json : bool; quiet : bool; compact : bool }

let cli_json io value = if io.compact then Json.print value else Json.print_pretty value

let failure_line code message =
  Json.print
    (Json.record
       [
         ("ok", Json.boolean false);
         ("error", Json.record [ ("code", Json.text code); ("message", Json.text message) ]);
       ])
  ^ "\n"

let version argv =
  let has flag = List.mem flag argv in
  let { Host.variant; target } = Host.build in
  if has "--json" then
    Json.print
      (Json.record
         [
           ("name", Json.text bin);
           ("version", Json.text Version.current);
           ("variant", Json.text variant);
           ("target", match target with Some target -> Json.text target | None -> Json.null);
         ])
  else if has "--short" then Version.current
  else
    bin ^ " " ^ Version.current ^ " ("
    ^ (match target with Some target -> "binary, " ^ target | None -> variant)
    ^ ")"

let is_version flag = flag = "--version" || flag = "-V" || flag = "-v"

let[@tail_mod_cons] rec before_separator = function
  | [] | "--" :: _ -> []
  | token :: rest -> token :: before_separator rest

(** Tells the user once which database an implicit path resolved to. *)
let notice argv db =
  let silenced =
    db <> None
    || Host.env "GHOSTPAW_QUIET" = Some "1"
    || List.mem "--quiet" (before_separator argv)
    || match Host.env "GHOSTPAW_CODEX_DB" with Some path -> path <> "" | None -> false
  in
  if not silenced then Host.err ("using default db " ^ Opening.default_path () ^ "\n")

let exit_code (result : Tool.t) =
  match result.body with
  | Clarify _ -> 2
  | Failure { code = "invalid_input"; _ } -> 2
  | Failure { code = "not_found"; _ } -> 3
  | Failure _ -> 1
  | Success _ | No_op _ -> 0

(* {1 Generic tool interface: tools, describe, call, <tool>, skill, mcp} *)

let normalize name = Text.lowercase (Text.replace_all (Text.replace_all name "-" "") "_" "")
let one_line text = Text.replace_spaces text

let describe (tool : Tools.t) =
  let row (key, (schema : Json_schema.t)) =
    let kind = match Json_schema.kinds schema with [] -> "oneOf" | types -> Text.concat "," types in
    key ^ " | " ^ kind ^ " | "
    ^ string_of_bool (List.mem key tool.schema.required)
    ^ " | "
    ^ Option.value schema.description ~default:""
  in
  tool.name ^ "\n" ^ tool.description ^ "\nUse when: " ^ tool.when_to_use ^ "\nNot for: "
  ^ tool.when_not_to_use ^ "\nRead only: " ^ string_of_bool tool.read_only
  ^ "\n\nParameter | Type | Required | Description\n"
  ^ Text.concat "\n" (List.map row tool.schema.properties)
  ^ "\n\n"
  ^ Json.print_pretty tool.schema.json
  ^ "\n"

exception Bad_input of string

(** Flag values of [<tool> --parameter value], coerced by schema and validated afterwards. *)
let rec coerce (schema : Json_schema.t) value =
  match Json_schema.kind_name schema with
  | "number" | "integer" -> Json.number (Num.of_text value)
  | "boolean" -> (
      match value with
      | "true" -> Json.boolean true
      | "false" -> Json.boolean false
      | _ -> raise (Bad_input "Expected true or false"))
  | "object" | "array" -> Json.parse value
  | _ -> Json.text value

and parameters (tool : Tools.t) values = function
  | [] -> Json.record values
  | flag :: rest when Text.starts_with flag "--" -> (
      let name, inline = Args.split_flag flag in
      let key = Text.sub name 2 (Text.length name - 2) in
      match
        List.find_opt (fun (name, _) -> normalize name = normalize key) tool.schema.properties
      with
      | None -> Args.usage_error ("Unknown parameter: " ^ key)
      | Some (property, schema) ->
          let is_flag = function [] -> true | next :: _ -> next = "" || Text.starts_with next "--" in
          let raw, rest =
            match (inline, rest) with
            | Some raw, _ -> (raw, rest)
            | None, _ when Json_schema.kind_name schema = "boolean" && is_flag rest -> ("true", rest)
            | None, raw :: rest -> (raw, rest)
            | None, [] -> Args.usage_error ("Missing value: " ^ key)
          in
          let value =
            match schema.items with
            | Some items when not (Text.starts_with raw "[") ->
                let prior =
                  match List.assoc_opt property values with
                  | Some list -> Json.items list
                  | None -> []
                in
                Json.list Fun.id (prior @ [ coerce items raw ])
            | _ -> coerce schema raw
          in
          parameters tool (Json.assign values property value) rest)
  | flag :: _ -> Args.usage_error ("Expected parameter flag: " ^ flag)

let overview =
  bin ^ " " ^ Version.current ^ "\n" ^ about ^ "\n\nUsage: " ^ bin
  ^ " [--db path] <command>\nCommands: tools [--json], describe <tool>, call <tool> [JSON|-], \
     <tool> --parameter value, mcp, skill\nOptions: --help, --version, --compact\n\n"

let generic argv =
  let json = List.mem "--json" argv and quiet = List.mem "--quiet" argv in
  let out text = if not quiet then Host.out text in
  let fail ?(code = 2) message =
    Host.err (message ^ "\n");
    if json then out (failure_line "cli_error" message);
    Exit code
  in
  let rec options db compact kept = function
    | "--db" :: path :: rest when path <> "" && not (Args.looks_like_flag path) ->
        options (Some path) compact kept rest
    | "--db" :: _ -> Args.usage_error "--db requires a path"
    | "--compact" :: rest -> options db true kept rest
    | token :: rest -> options db compact (token :: kept) rest
    | [] -> (db, compact, List.rev kept)
  in
  let call db compact (tool : Tools.t) input =
    match Json_schema.validate tool.schema input with
    | _ :: _ as problems -> fail (Text.concat "\n" problems)
    | [] -> (
        notice argv db;
        match
          Opening.run (Opening.resolve db) ~read_only:tool.read_only (fun context ->
              if tool.name = "retire_belief" then Host.err (tool.description ^ "\n");
              tool.run context input)
        with
        | result ->
            out (cli_json { json; quiet; compact } (Tool.to_json result) ^ "\n");
            Exit (exit_code result)
        | exception Opening.Refused { message; exit } -> fail ~code:exit message
        | exception error -> fail ~code:70 (Fault.describe error))
  in
  let input_of (tool : Tools.t) command args =
    if command <> "call" then parameters tool [] args
    else
      match args with
      | _ :: _ :: _ -> Args.usage_error "Expected a single JSON argument"
      | [ "-" ] -> Json.parse (Host.read_stdin ())
      | [ raw ] -> Json.parse raw
      | [] -> Json.parse (if Host.stdin_is_tty () then "{}" else Host.read_stdin ())
  in
  let run db compact command args =
    match command with
    | "help" | "--help" | "-h" ->
        out
          (overview
          ^ Text.concat "\n"
              (List.map (fun (t : Tools.t) -> t.name ^ "  " ^ t.description) Tools.all)
          ^ "\n");
        Exit 0
    | "tools" ->
        out
          ((if json then Json.print_pretty (Json.list Tools.to_json Tools.all)
            else
              Text.concat "\n"
                (List.map (fun (t : Tools.t) -> t.name ^ "\t" ^ one_line t.description) Tools.all))
          ^ "\n");
        Exit 0
    | "skill" -> (
        match Skill.command args with
        | Ok text ->
            out (if json then Json.print (Json.text text) ^ "\n" else text);
            Exit 0
        | Error message -> fail message)
    | "mcp" ->
        notice argv db;
        Serve_mcp db
    | _ -> (
        let named = command = "call" || command = "describe" in
        let name, args =
          match args with
          | name :: rest when named -> (name, rest)
          | _ when named -> ("", [])
          | _ -> (command, args)
        in
        match List.find_opt (fun (t : Tools.t) -> normalize t.name = normalize name) Tools.all with
        | None -> fail ("Unknown tool: " ^ name)
        | Some tool when command = "describe" ->
            out
              (if json then Json.print_pretty (Tools.to_json tool) ^ "\n" else describe tool);
            Exit 0
        | Some tool -> (
            match input_of tool command args with
            | input -> call db compact tool input
            | exception (Opening.Refused _ as refused) -> raise refused
            | exception Bad_input message -> fail ("Invalid input: " ^ message)
            | exception error -> fail ("Invalid input: " ^ Fault.message error)))
  in
  let skipped token = token = "--quiet" || token = "--no-color" || token = "--json" in
  match
    let db, compact, args = options None false [] (List.filter (fun t -> not (skipped t)) argv) in
    match args with [] -> run db compact "help" [] | command :: args -> run db compact command args
  with
  | outcome -> outcome
  | exception Opening.Refused { message; exit } -> fail ~code:exit message

(* {1 Command interface} *)

type globals = { io : io; db : string option; help : bool; args : string list }

exception Print_version

(** Global flags may appear anywhere before [--]. *)
let globals argv =
  let has flag = List.mem flag argv in
  let rec scan state kept = function
    | "--db" :: rest -> (
        match rest with
        | path :: rest when path <> "" && not (Args.looks_like_flag path) ->
            scan { state with db = Some path } kept rest
        | _ -> Args.usage_error "--db requires a path")
    | "--json" :: rest -> scan state kept rest
    | "--quiet" :: rest -> scan state kept rest
    | "--compact" :: rest -> scan { state with io = { state.io with compact = true } } kept rest
    | ("--help" | "-h") :: rest -> scan { state with help = true } kept rest
    | "--no-color" :: rest -> scan state kept rest
    | token :: _ when is_version token -> raise Print_version
    | token :: rest when Text.starts_with token "--db=" ->
        let path = Args.strip "--db=" token in
        if path = "" || Args.looks_like_flag path then Args.usage_error "--db requires a path"
        else scan { state with db = Some path } kept rest
    | ([] | "--" :: _) as rest -> { state with args = List.rev_append kept rest }
    | token :: rest -> scan state (token :: kept) rest
  in
  scan
    {
      io = { json = has "--json" || has "-j"; quiet = has "--quiet" || has "-q"; compact = false };
      db = None;
      help = false;
      args = [];
    }
    [] argv

let rec starts_with_path path args =
  match (path, args) with
  | [], _ -> true
  | (part : string) :: path, arg :: args -> part = arg && starts_with_path path args
  | _ :: _, [] -> false

let find_command args =
  let matching length =
    List.find_opt (fun c -> List.length c.path = length && starts_with_path c.path args) commands
  in
  match matching 2 with Some command -> Some command | None -> matching 1

let global_help =
  "Global flags: --json/-j (all read commands), --quiet/-q, --help/-h, --db <path>\n\
   GHOSTPAW_OUTPUT=json opts into JSON output.\n"

let describe_db db =
  "Database: "
  ^ Host.absolute (Opening.resolve db)
  ^ "\n\
     Use --db <path> or GHOSTPAW_CODEX_DB to override the default ~/.ghostpaw/codex.db. Default \
     opens print using default db <path> on stderr; suppress with --quiet or GHOSTPAW_QUIET=1."

let help_text db args entry =
  match entry with
  | Some command -> Args.help (spec command) ^ global_help
  | None -> (
      let prefix = Text.concat " " args in
      match List.filter (fun c -> Text.starts_with (path_name c) prefix) commands with
      | [] -> Args.usage_error ("Unknown command: " ^ prefix)
      | matches ->
          bin ^ " " ^ Version.current ^ "\n" ^ about ^ "\n\n" ^ describe_db db ^ "\n\nCommands:\n"
          ^ Text.concat "\n" (List.map (fun c -> "  " ^ path_name c) matches)
          ^ (if List.is_empty args then
               "\n\
               \  alias add|remove|list\n\
               \  migrate, mcp, skill, tools [--json], describe <tool>, call <tool> [JSON|-], \
                completions <bash|zsh|fish>, version"
             else "")
          ^ "\n\
             Global flags: --db <path>, --json/-j, --quiet/-q, --compact, --claim/-c, --help/-h, \
             --version/-V/-v, --no-color\n\
             --json applies to all read commands; GHOSTPAW_OUTPUT=json opts into JSON output.\n")

let completions shell =
  let paths =
    List.fold_left
      (fun seen word -> if List.mem word seen then seen else seen @ [ word ])
      []
      (Slice.concat_map (fun c -> c.path) commands)
  in
  let words =
    Text.concat " "
      (paths
      @ [
          "alias"; "add"; "remove"; "list"; "migrate"; "mcp"; "skill"; "tools"; "describe"; "call";
          "completions"; "version";
        ])
  in
  match shell with
  | "bash" -> "complete -W '" ^ words ^ "' " ^ bin ^ "\n"
  | "zsh" -> "#compdef " ^ bin ^ "\n_arguments '*:command:(" ^ words ^ ")'\n"
  | _ -> "complete -c " ^ bin ^ " -f -a '" ^ words ^ "'\n"

let text_output io text = if not io.quiet then Host.out (if io.json then Json.print (Json.text text) ^ "\n" else text)

let migrate g =
  if g.help then
    text_output g.io
      ("Usage: " ^ bin
     ^ " [--db path] migrate\n\
        Create or upgrade the database schema. Schema upgrades are reported on stderr.\n")
  else if List.length g.args <> 1 then Args.usage_error "migrate accepts no arguments"
  else
    let db, { Opening.before; after } =
      Opening.open_write ~force:true (Opening.resolve g.db)
    in
    Db.close db;
    if g.io.json && not g.io.quiet then
      Host.out
        (Json.print
           (Json.record
              [ ("ok", Json.boolean true); ("before", Json.int before); ("after", Json.int after) ])
        ^ "\n")

let list_aliases g =
  let aliases = Opening.run (Opening.resolve g.db) ~read_only:true Aliases.list in
  let render separator =
    Plain.lines (fun (a : Aliases.t) -> a.term ^ separator ^ a.alias) aliases
  in
  if g.io.quiet then Host.out (render " ")
  else if g.io.json then
    Host.out
      (Json.print
         (Json.record [ ("ok", Json.boolean true); ("data", Json.list Codec.alias aliases) ])
      ^ "\n")
  else Host.out (if List.is_empty aliases then "No aliases.\n" else render "  ");
  0

let change_alias g action term alias =
  let term, alias, found =
    Opening.run (Opening.resolve g.db) ~read_only:false (fun db ->
        let term, alias = Aliases.words term alias in
        if action = "remove" then (term, alias, Aliases.remove db term alias)
        else
          let exists =
            List.exists (fun (a : Aliases.t) -> a.term = term && a.alias = alias) (Aliases.list db)
          in
          Aliases.add db term alias ~now:(Clock.now ());
          (term, alias, exists))
  in
  let pair = term ^ " -> " ^ alias in
  let ok = action = "add" || found in
  let text =
    if action = "add" then (if found then "Alias exists: " else "Added alias: ") ^ pair
    else if found then "Removed alias: " ^ pair
    else "Alias not found: " ^ pair ^ ". Use alias list to inspect configured aliases."
  in
  if not ok then Host.err (text ^ "\n");
  (if not g.io.quiet then
     if g.io.json then
       Host.out
         (Json.print
            (Json.record
               [ ("ok", Json.boolean ok); ("term", Json.text term); ("alias", Json.text alias) ])
         ^ "\n")
     else if ok then Host.out (text ^ "\n"));
  if ok then 0 else 3

let alias argv g =
  if g.help then (
    text_output g.io (bin ^ " alias add <term> <alias> | remove <term> <alias> | list\n");
    0)
  else
    match g.args with
    | [ _; "list" ] ->
        notice argv g.db;
        list_aliases g
    | [ _; (("add" | "remove") as action); term; alias ] ->
        notice argv g.db;
        change_alias g action term alias
    | _ -> Args.usage_error "Usage: alias add <term> <alias> | remove <term> <alias> | list"

(** Replaces a lone [-] positional (or absent arguments) by a JSON object read from stdin. *)
let with_stdin command (spec : Args.spec) rest =
  let takes_value token =
    (not (Text.contains token "="))
    && List.exists
         (fun (a : Args.argument) ->
           a.kind <> Boolean
           && (token = "--" ^ a.name || a.short <> None && token = "-" ^ Option.get a.short))
         spec.flags
  in
  let[@tail_mod_cons] rec positions index ended = function
    | [] -> []
    | "--" :: rest when not ended -> positions (index + 1) true rest
    | token :: rest when (not ended) && token <> "-" && Text.starts_with token "-" -> (
        match rest with
        | _ :: rest when takes_value token -> positions (index + 2) ended rest
        | _ -> positions (index + 1) ended rest)
    | token :: rest -> (index, token) :: positions (index + 1) ended rest
  in
  let read () =
    let raw = Host.read_stdin () in
    if is_import command then [ ("input", Json.text raw) ]
    else if Text.is_blank raw then []
    else
      match Json.parse raw with
      | exception _ -> Args.usage_error "Invalid stdin JSON"
      | json when Json.is_object json -> Json.fields json
      | _ -> Args.usage_error "Expected stdin JSON object"
  in
  match positions 0 false rest with
  | [ (at, "-") ] -> (read (), List.filteri (fun index _ -> index <> at) rest)
  | _ when List.is_empty rest && not (Host.stdin_is_tty ()) -> (read (), rest)
  | _ -> ([], rest)

let required_name problem =
  if Text.starts_with problem "$." && Text.ends_with problem ": required" then
    let name = Text.sub problem 2 (Text.length problem - 12) in
    if name = "" || Text.contains name ":" then None else Some name
  else None

let show_many g ids =
  let results =
    Opening.run (Opening.resolve g.db) ~read_only:true (fun db ->
        List.map
          (fun id -> (id, Tools.inspect db (Json.record [ ("beliefId", id) ])))
          ids)
  in
  let entries =
    List.map
      (fun (id, (result : Tool.t)) ->
        match result.body with
        | Success data | No_op data -> (Tool.data_json data, None)
        | Failure f ->
            (Json.record [ ("id", id); ("error", Tool.failure_json f) ], Some (f.code, f.message))
        | Clarify _ -> (Json.record [ ("id", id) ], None))
      results
  in
  let failures = List.filter_map snd entries in
  Host.err (Text.concat "" (List.map (fun (_, message) -> message ^ "\n") failures));
  let ok = failures = [] and total = List.length ids in
  (if g.io.json && not g.io.quiet then
     let entities = Slice.concat_map (fun (_, (r : Tool.t)) -> r.entities) results in
     Host.out
       (cli_json g.io
          (Json.record
             [
               ("ok", Json.boolean ok);
               ("outcome", Json.text (if ok then "success" else "error"));
               ( "summary",
                 Json.text
                   ("Found "
                   ^ string_of_int (total - List.length failures)
                   ^ " of " ^ string_of_int total ^ " beliefs.") );
               ("entities", Json.list Fun.id entities);
               ("data", Json.record [ ("beliefs", Json.list fst entries) ]);
             ])
       ^ "\n")
   else
     let { quiet; compact; _ } = g.io in
     let render (_, result) =
       if Tool.is_ok result then
         Some (Plain.render result ~action:None ~input:Json.null ~quiet ~compact)
       else None
     in
     Host.out (Text.concat (if quiet then "" else "\n") (List.filter_map render results)));
  if ok then 0 else if List.for_all (fun (code, _) -> code = "not_found") failures then 3 else 1

(** Suggests [@path] when an import text is really the name of an existing file. *)
let hint_file command rest input (result : Tool.t) =
  match result.body with
  | Failure ({ code = "invalid_input"; _ } as failure) when is_import command -> (
      match Json.get input "input" with
      | path
        when Json.is_text path
             && List.mem (Json.to_text path) rest
             && Host.is_file (Json.to_text path) ->
          let message = failure.message ^ " Did you mean @" ^ Json.to_text path ^ "?" in
          { result with body = Failure { failure with message } }
      | _ -> result)
  | _ -> result

let report_failure (result : Tool.t) =
  Host.err
    (match result.body with
    | Clarify { missing; _ } ->
        result.summary ^ "\n"
        ^
        if List.is_empty missing then ""
        else
          "Missing: " ^ Text.concat ", " (List.map (fun n -> "--" ^ Args.kebab n) missing) ^ "\n"
    | Failure { message; recovery; _ } ->
        message ^ "\n" ^ (match recovery with Some text -> text ^ "\n" | None -> "")
    | Success _ | No_op _ -> "")

let run_tool g command rest input =
  let tool = command.tool in
  let result =
    Opening.run (Opening.resolve g.db) ~read_only:tool.read_only (fun db ->
        if tool.name = "retire_belief" then Host.err (tool.description ^ "\n");
        tool.run db input)
  in
  let result = hint_file command rest input result in
  let code = exit_code result in
  let { json; quiet; compact } = g.io in
  if code <> 0 then report_failure result;
  if json && not quiet then Host.out (cli_json g.io (Tool.to_json result) ^ "\n")
  else if code = 0 then (
    Host.out (Plain.render result ~action:command.action ~input ~quiet ~compact);
    if not quiet then
      List.iter
        (fun ({ warning; text } : Tool.warning) ->
          if warning <> "empty_result" && warning <> "no_match" then
            Host.err ("warning: " ^ text ^ "\n"))
        result.warnings);
  code

let execute argv g command =
  let length = List.length command.path in
  let rest = List.filteri (fun index _ -> index >= length) g.args in
  let spec = spec command in
  let base, rest = with_stdin command spec rest in
  let parsed = Args.parse rest spec in
  let ids =
    if not (is_show command) then []
    else match List.assoc_opt "beliefId" parsed with Some v when Json.is_array v -> Json.items v | _ -> []
  in
  let parsed =
    match ids with [] -> parsed | first :: _ -> Json.assign parsed "beliefId" first
  in
  let assign fields (key, value) = Json.assign fields key value in
  let fields = List.fold_left assign base parsed in
  let fields =
    match command.action with
    | Some action -> Json.assign fields "action" (Json.text action)
    | None -> fields
  in
  let input = Json.record fields in
  match Json_schema.validate command.tool.schema input with
  | [] -> (
      notice argv g.db;
      match ids with
      | _ :: _ :: _ -> show_many g ids
      | _ -> run_tool g command rest input)
  | problems ->
      let missing = List.filter_map required_name problems in
      let positionals = List.map (fun name -> "<" ^ name ^ ">") command.positionals in
      Args.usage_error
        ((if List.is_empty missing then Text.concat "\n" problems
          else "Missing required argument: " ^ Text.concat ", " missing ^ ".")
        ^ " Usage: " ^ spec.command ^ " " ^ Text.concat " " positionals ^ " [flags]. See "
        ^ spec.command ^ " --help.")

let print_version g_quiet argv = if not g_quiet then Host.out (version argv ^ "\n")

let command_line argv =
  let g = globals argv in
  match g.args with
  | "version" :: _ ->
      print_version g.io.quiet argv;
      0
  | args -> (
      let g =
        match args with
        | "help" :: args -> { g with help = true; args }
        | [] -> { g with help = true }
        | _ -> g
      in
      match g.args with
      | "migrate" :: rest ->
          if (not g.help) && rest = [] then notice argv g.db;
          migrate g;
          0
      | "alias" :: _ -> alias argv g
      | args when g.help ->
          let text = help_text g.db args (find_command args) in
          text_output g.io text;
          0
      | "completions" :: shell -> (
          match shell with
          | ("bash" | "zsh" | "fish") as shell :: _ ->
              text_output g.io (completions shell);
              0
          | _ -> Args.usage_error "Expected completion shell: bash, zsh or fish")
      | args -> (
          match find_command args with
          | Some command -> execute argv g command
          | None ->
              if not g.io.quiet then Host.err ("See " ^ bin ^ " --help for commands.\n");
              Args.usage_error ("Unknown command: " ^ Text.concat " " args)))

(** The first bare word decides between the command and the generic tool interface. *)
let is_generic argv =
  let rec first = function
    | "--db" :: _ :: rest -> first rest
    | token :: rest when Text.starts_with token "-" -> first rest
    | token :: _ -> Some token
    | [] -> None
  in
  let plain name = Text.replace_all (Text.replace_all name "-" "") "_" "" in
  match first argv with
  | None -> false
  | Some ("tools" | "describe" | "call" | "mcp" | "skill") -> true
  | Some word -> List.exists (fun (tool : Tools.t) -> plain tool.name = plain word) Tools.all

let long_flags argv =
  let[@tail_mod_cons] rec expand = function
    | [] -> []
    | "--" :: _ as rest -> rest
    | "-q" :: rest -> "--quiet" :: expand rest
    | "-j" :: rest -> "--json" :: expand rest
    | token :: rest -> token :: expand rest
  in
  expand (if Host.env "GHOSTPAW_OUTPUT" = Some "json" then "--json" :: argv else argv)

let run argv =
  let argv = long_flags argv in
  let quiet = List.mem "--quiet" argv in
  if List.exists is_version (before_separator argv) then (
    print_version quiet argv;
    Exit 0)
  else if is_generic argv then generic argv
  else
    (* Short flags are long by now, except after "--", where they are looked for all the same. *)
    let io_json = List.mem "--json" argv || List.mem "-j" argv in
    let io_quiet = quiet || List.mem "-q" argv in
    let fail code message =
      Host.err (message ^ "\n");
      if io_json && not io_quiet then
        Host.out
          (failure_line
             (match code with 2 -> "usage_error" | 3 -> "not_found" | _ -> "internal_error")
             message);
      Exit code
    in
    match command_line argv with
    | code -> Exit code
    | exception Print_version ->
        print_version io_quiet argv;
        Exit 0
    | exception Opening.Refused { message; exit } -> fail exit message
    | exception error ->
        let code =
          match Fault.code error with Some Validation -> 2 | Some Not_found -> 3 | _ -> 70
        in
        fail code (Fault.message error)
