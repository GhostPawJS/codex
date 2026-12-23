(** The generated agent skill document and the [skill] command. *)

let commands =
  [
    ("search_codex", "search");
    ("remember_belief", "belief add");
    ("inspect_codex_item", "belief show");
    ("revise_belief", "belief confirm|correct|merge|forget|defer");
    ("retire_belief", "belief retire");
    ("dismiss_proximity", "proximity dismiss");
    ("review_codex", "review");
  ]

(** A guide with every tool mention annotated by its CLI equivalent. *)
let guide (guide : Guides.t) =
  List.fold_left
    (fun content (tool, command) ->
      let name = "`" ^ tool ^ "`" in
      Text.replace_all content name (name ^ " (CLI: `ghostpaw-codex " ^ command ^ "`)"))
    guide.content commands

let heading (tool : Tools.t) =
  let command =
    match tool.name with
    | "revise_belief" -> "belief confirm"
    | "import_beliefs" -> "belief import"
    | name -> Option.value (List.assoc_opt name commands) ~default:name
  in
  "## " ^ tool.name ^ " (CLI: ghostpaw-codex " ^ command ^ ")"

let rec type_name (schema : Json_schema.t) =
  match (Json_schema.kinds schema, schema.items) with
  | [ "array" ], Some items -> "array of " ^ type_name items
  | [], _ -> "any"
  | types, _ -> Text.concat "," types

let row (schema : Json_schema.t) (name, (property : Json_schema.t)) =
  let values =
    if List.is_empty (Json_schema.choices property) then ""
    else Text.concat ", " (List.map Json.display (Json_schema.choices property)) ^ ". "
  in
  let description = Option.value property.description ~default:"" in
  let description = Text.replace_all (Text.replace_all description "|" "\\|") "\n" " " in
  "| " ^ name ^ " | " ^ type_name property ^ " | "
  ^ (if List.mem name schema.required then "yes" else "no")
  ^ " | " ^ values ^ description ^ " |"

let tool_section (tool : Tools.t) =
  [
    heading tool;
    "";
    tool.description;
    "";
    "Use when: " ^ tool.when_to_use;
    "";
    "Not for: " ^ tool.when_not_to_use;
    "";
    (if tool.read_only then "Read-only." else "Writes: " ^ Tools.side_effects tool ^ ".");
    "";
    "| Parameter | Type | Required | Values / description |";
    "| --- | --- | --- | --- |";
  ]
  @ List.map (row tool.schema) tool.schema.properties
  @ [ ""; "Example: `ghostpaw-codex call " ^ tool.name ^ " '" ^ Json.print tool.example ^ "'`"; "" ]

let quoted text = Json.print (Json.text text)

(** [SKILL.md], byte for byte. *)
let markdown () =
  Text.concat "\n"
    ([
       "---";
       "name: " ^ Manual.name;
       "description: " ^ quoted Manual.description;
       "license: " ^ quoted Manual.license;
       "compatibility: " ^ quoted Manual.compatibility;
       "---";
       "";
       "# " ^ Manual.name;
       "";
       Manual.installation;
       "";
       Manual.cheat_sheet;
       "";
       Manual.about;
       "";
       "## Calling tools";
       "";
       "MCP: connect to ghostpaw-codex, then call a tool by name with its JSON arguments.";
       "";
       "CLI: `ghostpaw-codex call <tool> '<JSON object>'` or `ghostpaw-codex <tool> --parameter \
        value`.";
       "";
       "Inspect schemas with `ghostpaw-codex describe <tool>`. Use `--db <path>` to select a \
        database.";
       "";
     ]
    @ Slice.concat_map tool_section Tools.all
    @ [ "## Workflow guides"; "" ]
    @ List.map
        (fun (guide : Guides.t) ->
          "- `ghostpaw-codex skill " ^ guide.name ^ "`: " ^ guide.description)
        Guides.all
    @ [ ""; "## Principles"; "" ]
    @ List.map (fun (trait : Soul.trait) -> "- " ^ trait.principle) Soul.traits
    @ [
        "";
        "## Without the binary";
        "";
        "For npm-based environments (Node 24+), run tools with `npx -y @ghostpaw/codex ...`.";
        "";
        "Harnesses embedding it in code can import `@ghostpaw/codex` as a library.";
        "";
      ])

let usage =
  "Usage: ghostpaw-codex skill\n       ghostpaw-codex skill --list\n       ghostpaw-codex skill <guide>\n"

let distance a b =
  let a = Text.units a and b = Text.units b in
  let columns = Array.length a in
  let row = ref (Array.init (columns + 1) Fun.id) in
  for i = 0 to Array.length b - 1 do
    let above = !row in
    let next = Array.make (columns + 1) (i + 1) in
    for j = 0 to columns - 1 do
      let cost = if b.(i) = a.(j) then 0 else 1 in
      next.(j + 1) <- min (min (next.(j) + 1) (above.(j + 1) + 1)) (above.(j) + cost)
    done;
    row := next
  done;
  !row.(columns)

(** Runs [skill ...]; [Error] carries a usage message. *)
let command = function
  | [] -> Ok (markdown ())
  | [ ("--help" | "-h") ] -> Ok usage
  | [ "--list" ] ->
      Ok
        (Text.concat "\n"
           (List.map (fun (g : Guides.t) -> g.name ^ "  " ^ g.description) Guides.all)
        ^ "\n")
  | name :: rest -> (
      match (Guides.find name, rest) with
      | Some found, [] -> Ok (guide found)
      | _ ->
          let nearer (best, score) (g : Guides.t) =
            let candidate = distance name g.name in
            if candidate < score then (g.name, candidate) else (best, score)
          in
          let closest, _ = List.fold_left nearer ("", max_int) Guides.all in
          Error
            ("Unknown guide: " ^ name ^ "; did you mean " ^ closest
           ^ "? See ghostpaw-codex skill --list."))
