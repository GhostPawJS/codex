(** The [tools] namespace of the npm package. *)

let text name = Json.text name
let field = Json.get

(* {1 Definitions} *)

type handler = Db.t -> Json.t -> Json.t

external of_handler : handler -> Json.t = "%identity"

let handler (tool : Tools.t) : handler = fun db input -> Tool.to_json (tool.run db input)

let definition (tool : Tools.t) handler =
  Json.record
    [
      ("name", text tool.name);
      ("description", text tool.description);
      ("whenToUse", text tool.when_to_use);
      ("whenNotToUse", text tool.when_not_to_use);
      ("sideEffects", text (Tools.side_effects tool));
      ("readOnly", Json.boolean tool.read_only);
      ("inputSchema", tool.schema.json);
      ("handler", of_handler handler);
      ("supportsClarification", Json.boolean tool.clarifies);
      ("targetKinds", Json.list text [ tool.target ]);
      ( "inputDescriptions",
        Json.record (List.map (fun (name, value) -> (name, text value)) tool.input_descriptions) );
      ("outputDescription", text tool.output_description);
    ]

let searchCodexToolName = Tools.search_codex.name
let searchCodexToolHandler = handler Tools.search_codex
let searchCodexTool = definition Tools.search_codex searchCodexToolHandler
let reviewCodexToolName = Tools.review_codex.name
let reviewCodexToolHandler = handler Tools.review_codex
let reviewCodexTool = definition Tools.review_codex reviewCodexToolHandler
let inspectCodexItemToolName = Tools.inspect_codex_item.name
let inspectCodexItemToolHandler = handler Tools.inspect_codex_item
let inspectCodexItemTool = definition Tools.inspect_codex_item inspectCodexItemToolHandler
let rememberBeliefToolName = Tools.remember_belief.name
let rememberBeliefToolHandler = handler Tools.remember_belief
let rememberBeliefTool = definition Tools.remember_belief rememberBeliefToolHandler
let reviseBeliefToolName = Tools.revise_belief.name
let reviseBeliefToolHandler = handler Tools.revise_belief
let reviseBeliefTool = definition Tools.revise_belief reviseBeliefToolHandler
let retireBeliefToolName = Tools.retire_belief.name
let retireBeliefToolHandler = handler Tools.retire_belief
let retireBeliefTool = definition Tools.retire_belief retireBeliefToolHandler
let dismissProximityToolName = Tools.dismiss_proximity.name
let dismissProximityToolHandler = handler Tools.dismiss_proximity
let dismissProximityTool = definition Tools.dismiss_proximity dismissProximityToolHandler
let importBeliefsToolName = Tools.import_beliefs.name
let importBeliefsToolHandler = handler Tools.import_beliefs
let importBeliefsTool = definition Tools.import_beliefs importBeliefsToolHandler

let codexTools =
  Json.list Fun.id
    [
      searchCodexTool;
      reviewCodexTool;
      inspectCodexItemTool;
      rememberBeliefTool;
      reviseBeliefTool;
      retireBeliefTool;
      dismissProximityTool;
      importBeliefsTool;
    ]

let listCodexToolDefinitions () = Json.of_array (Array.copy (Json.to_array codexTools))

let getCodexToolByName name =
  Given.nullable Fun.id
    (List.find_opt (fun tool -> Json.to_text (field tool "name") = name) (Json.items codexTools))

let defineCodexTool (tool : Json.t) = tool

let codexToolMappings =
  let mapping ?action ?view source tool =
    Json.record
      ([ ("source", text source); ("tool", text tool) ]
      @ Codec.optional "view" text view
      @ Codec.optional "action" text action)
  in
  Json.list Fun.id
    [
      mapping "recall" searchCodexToolName;
      mapping "listFlags" reviewCodexToolName ~view:"flags";
      mapping "getStatus" reviewCodexToolName ~view:"status";
      mapping "listLog" reviewCodexToolName ~view:"log";
      mapping "getTrends" reviewCodexToolName ~view:"trends";
      mapping "getBeliefDetail" inspectCodexItemToolName;
      mapping "getBeliefLineage" inspectCodexItemToolName;
      mapping "listBeliefProximity" inspectCodexItemToolName;
      mapping "importBeliefs" importBeliefsToolName;
      mapping "listBeliefs" reviewCodexToolName ~view:"list";
      mapping "remember" rememberBeliefToolName;
      mapping "confirmBelief" reviseBeliefToolName ~action:"confirm";
      mapping "correctBelief" reviseBeliefToolName ~action:"correct";
      mapping "mergeBeliefs" reviseBeliefToolName ~action:"merge";
      mapping "forgetBelief" reviseBeliefToolName ~action:"forget";
      mapping "deferBelief" reviseBeliefToolName ~action:"defer";
      mapping "deleteBelief" retireBeliefToolName;
      mapping "dismissProximityPair" dismissProximityToolName;
    ]

(* {1 Schema builders} *)

let typed kind description = Json.record [ ("type", text kind); ("description", description) ]
let stringSchema description = typed "string" description
let numberSchema description = typed "number" description
let integerSchema description = typed "integer" description
let booleanSchema description = typed "boolean" description
let nullableStringSchema description = typed "string" description

let arraySchema items description =
  Json.record [ ("type", text "array"); ("items", items); ("description", description) ]

let objectSchema properties required description =
  Json.record
    [
      ("type", text "object");
      ("properties", properties);
      ("required", Given.default (Json.list Fun.id []) required);
      ("description", description);
    ]

let enumSchema values description =
  Json.record [ ("type", text "string"); ("enum", values); ("description", description) ]

let literalSchema value description = enumSchema (Json.list Fun.id [ value ]) description

let oneOfSchema schemas description =
  Json.record [ ("oneOf", schemas); ("description", description) ]

(* {1 Results} *)

let toolWarning code message = Json.record [ ("code", code); ("message", message) ]

let result ~ok ~outcome summary body options =
  let filled name =
    let value = field options name in
    if List.is_empty (Json.items value) then [] else [ (name, value) ]
  in
  let entities = field options "entities" in
  Json.record
    ([
       ("ok", Json.boolean ok);
       ("outcome", text outcome);
       ("summary", summary);
       ("entities", if Json.is_nullish entities then Json.list Fun.id [] else entities);
       body;
     ]
    @ filled "next" @ filled "warnings")

let toolSuccess summary data options =
  result ~ok:true ~outcome:"success" summary ("data", data) options

let toolNoOp summary data options = result ~ok:true ~outcome:"no_op" summary ("data", data) options

let toolNeedsClarification code question missing options =
  let clarification =
    Json.record [ ("code", code); ("question", question); ("missing", missing) ]
  in
  result ~ok:false ~outcome:"needs_clarification" question ("clarification", clarification) options

let toolFailure kind code summary message options =
  let error = Json.record [ ("kind", kind); ("code", code); ("message", message) ] in
  result ~ok:false ~outcome:"error" summary ("error", error) options

let translateToolError (error : Json.t) options =
  let next = field options "next" in
  let next = if Json.is_nullish next then None else Some (Json.items next) in
  try Fault.throw error
  with caught ->
    Tool.to_json (Tool.of_exn ?summary:(Codec.text_field options "summary") ?next caught)

let withToolHandling : Json.t -> Json.t -> Json.t =
  let wrap : (Json.t -> Json.t -> Json.t) -> Json.t -> Json.t -> Json.t =
    [%mel.raw
      {|(translate, run, options) => (...args) => {
	try {
		return run(...args);
	} catch (error) {
		return translate(error, options);
	}
}|}]
  in
  fun run options -> wrap translateToolError run options

(* {1 Hints and references} *)

let inspectItemNext id claim =
  Tool.inspect_next id ?claim:(if Json.is_nullish claim then None else Some (Json.to_text claim))

let useToolNext tool message suggested = Tool.use_tool tool message suggested
let reviewViewNext view message = Tool.review_next view message
let retryNext message suggested = Tool.hint "retry_with" message suggested
let searchNext query message = Tool.search_next query message
let dismissNext a b = Tool.dismiss_next a b
let reviseNext action id message = Tool.revise_next action id message

let beliefNotFoundHints id =
  Tool.not_found_next
    ("Search by query to find the current version of belief " ^ Json.display id ^ ".")
    "Check flags to see beliefs needing attention."
  |> Json.list Fun.id

let reference kind id title =
  Json.record [ ("kind", text kind); ("id", id); ("title", title) ]

let toBeliefIdRef id claim = reference "belief" id claim
let toBeliefRef belief = toBeliefIdRef (field belief "id") (field belief "claim")

let toDismissalRef dismissal =
  let a = field dismissal "beliefA" and b = field dismissal "beliefB" in
  reference "dismissal" a (text (Json.display a ^ {js|↔|js} ^ Json.display b))

let summarizeCount count singular plural =
  let noun =
    if count = 1 then singular
    else if Json.is_nullish plural then singular ^ "s"
    else Json.to_text plural
  in
  Json.display (Json.int count) ^ " " ^ noun
