(** Tool results: one typed payload per outcome, rendered to JSON or plain text at the edge. *)

type nearest = { id : int; claim : string; similarity : float }

type view =
  | List of Belief.t list
  | Flags of Review.flagged list
  | Log of Review.entry list
  | Status of Review.status
  | Trends of Review.trends
  | Duplicates of Review.pair list

type data =
  | Results of Recall.hit list
  | View of view
  | Inspected of Review.detail * Belief.t list
  | Remembered of Remember.result * nearest option
  | Revised of Belief.t
  | Unchanged of Revise.corrected
  | Corrected of Revise.corrected
  | Merged of Belief.t * int list
  | Retired of int list
  | Dismissed of Dismissal.t
  | Imported of Import.result

type failure = {
  kind : string;
  code : string;
  message : string;
  recovery : string option;
  details : Json.t option;
}

type body =
  | Success of data
  | No_op of data
  | Clarify of { code : string; missing : string list }
  | Failure of failure

type warning = { warning : string; text : string }

type t = {
  summary : string;
  entities : Json.t list;
  body : body;
  next : Json.t list;
  warnings : warning list;
}

let make ?(entities = []) ?(next = []) ?(warnings = []) summary body =
  { summary; entities; body; next; warnings }

let success ?entities ?next ?warnings summary data = make ?entities ?next ?warnings summary (Success data)
let clarify question missing = make question (Clarify { code = "missing_required_choice"; missing })

let failure ?next ?recovery ?details ~kind ~code summary message =
  make ?next summary (Failure { kind; code; message; recovery; details })

let is_ok t = match t.body with Success _ | No_op _ -> true | Clarify _ | Failure _ -> false

let outcome t =
  match t.body with
  | Success _ -> "success"
  | No_op _ -> "no_op"
  | Clarify _ -> "needs_clarification"
  | Failure _ -> "error"

let view_name = function
  | List _ -> "list"
  | Flags _ -> "flags"
  | Log _ -> "log"
  | Status _ -> "status"
  | Trends _ -> "trends"
  | Duplicates _ -> "duplicates"

let view_json = function
  | List beliefs -> Codec.beliefs beliefs
  | Flags flags -> Codec.flags flags
  | Log entries -> Codec.log entries
  | Status status -> Codec.status status
  | Trends trends -> Codec.trends trends
  | Duplicates pairs -> Codec.pairs pairs

let nearest_json { id; claim; similarity } =
  Json.record
    [ ("id", Json.int id); ("claim", Json.text claim); ("similarity", Json.number similarity) ]

let data_json = function
  | Results hits -> Json.record [ ("results", Codec.hits hits) ]
  | View view ->
      Json.record
        [
          ( "payload",
            Json.record [ ("view", Json.text (view_name view)); ("data", view_json view) ] );
        ]
  | Inspected (detail, lineage) ->
      Json.record [ ("detail", Codec.detail detail); ("lineage", Codec.beliefs lineage) ]
  | Remembered (result, nearest) ->
      Json.record
        (("belief", Codec.remembered result) :: Codec.optional "nearest" nearest_json nearest)
  | Revised belief -> Json.record [ ("belief", Codec.belief belief) ]
  | Unchanged result -> Json.record [ ("belief", Codec.corrected result) ]
  | Corrected result ->
      Json.record
        [
          ("belief", Codec.corrected result);
          ("supersededId", Json.int result.superseded_id);
          ("proximity", Codec.nearby result.proximity);
        ]
  | Merged (belief, ids) ->
      Json.record [ ("belief", Codec.belief belief); ("mergedIds", Json.list Json.int ids) ]
  | Retired ids -> Json.record [ ("deletedIds", Json.list Json.int ids) ]
  | Dismissed dismissal -> Json.record [ ("dismissal", Codec.dismissal dismissal) ]
  | Imported result -> Codec.import result

let failure_json f =
  Json.record
    ([ ("kind", Json.text f.kind); ("code", Json.text f.code); ("message", Json.text f.message) ]
    @ Codec.optional "details" Fun.id f.details
    @ Codec.optional "recovery" Json.text f.recovery)

let warning_json { warning; text } =
  Json.record [ ("code", Json.text warning); ("message", Json.text text) ]

let to_json t =
  let body =
    match t.body with
    | Success data | No_op data -> ("data", data_json data)
    | Clarify { code; missing } ->
        ( "clarification",
          Json.record
            [
              ("code", Json.text code);
              ("question", Json.text t.summary);
              ("missing", Json.list Json.text missing);
            ] )
    | Failure failure -> ("error", failure_json failure)
  in
  let unless_empty name encode = function [] -> [] | list -> [ (name, Json.list encode list) ] in
  Json.record
    ([
       ("ok", Json.boolean (is_ok t));
       ("outcome", Json.text (outcome t));
       ("summary", Json.text t.summary);
       ("entities", Json.list Fun.id t.entities);
       body;
     ]
    @ unless_empty "next" Fun.id t.next
    @ unless_empty "warnings" warning_json t.warnings)

(* {1 References and follow-up hints} *)

let entity ?claim id =
  Json.record
    [
      ("kind", Json.text "belief");
      ("id", Json.int id);
      ("title", match claim with Some claim -> Json.text claim | None -> Json.undefined);
    ]

let belief_ref (belief : Belief.t) = entity ~claim:belief.claim belief.id

let dismissal_ref (d : Dismissal.t) =
  Json.record
    [
      ("kind", Json.text "dismissal");
      ("id", Json.int d.belief_a);
      ("title", Json.text (Num.show d.belief_a ^ {js|↔|js} ^ Num.show d.belief_b));
    ]

let hint kind message ?tool suggested =
  Json.record
    ([ ("kind", Json.text kind); ("message", Json.text message) ]
    @ Codec.optional "tool" Json.text tool
    @ [ ("suggestedInput", suggested) ])

let use_tool tool message suggested = hint "use_tool" message ~tool suggested

let inspect_next ?claim id =
  let subject =
    match claim with Some claim when claim <> "" -> "\"" ^ claim ^ "\"" | _ -> Num.show id
  in
  hint "inspect_item"
    ("Inspect belief " ^ subject ^ ".")
    ~tool:"inspect_codex_item"
    (Json.record [ ("beliefId", Json.int id) ])

let review_next view message =
  hint "review_view" message ~tool:"review_codex" (Json.record [ ("view", Json.text view) ])

let retry_next message suggested = hint "retry_with" message suggested

let search_next query message =
  use_tool "search_codex" message (Json.record [ ("query", Json.text query) ])

let dismiss_next a b =
  use_tool "dismiss_proximity" "Dismiss this proximity pair if the beliefs are unrelated."
    (Json.record [ ("beliefA", Json.int a); ("beliefB", Json.int b) ])

let revise_next action id message =
  use_tool "revise_belief" message
    (Json.record [ ("action", Json.text action); ("beliefId", Json.int id) ])

let proximity_next id nearby limit =
  List.concat_map
    (fun (near : Proximity.near) ->
      [ inspect_next ~claim:near.belief.claim near.belief.id; dismiss_next id near.belief.id ])
    (Slice.take limit nearby)

(* {1 Failures} *)

let not_found_next search_message flags_message =
  [ use_tool "search_codex" search_message Json.undefined; review_next "flags" flags_message ]

let strip_period text =
  if Text.ends_with text "." then Text.sub text 0 (Text.length text - 1) else text

(** Translates any raised error into a recoverable failure. *)
let of_exn ?summary ?next error =
  let message = Fault.message error in
  match Fault.code error with
  | None ->
      failure ~kind:"system" ~code:"system_error"
        (Option.value summary ~default:"An unexpected error occurred.")
        message
  | Some code ->
      let kind, tool_code, default_next, recovery =
        match code with
        | Fault.Not_found ->
            ( "domain",
              "not_found",
              not_found_next "Search for the belief by query to find its current id."
                "Check flags to find beliefs needing attention.",
              Some
                (if Text.contains message " was superseded by " then
                   "Use the successor id shown above."
                 else
                   "The belief may have been superseded or deleted. Search by query to locate the \
                    current version.") )
        | Validation ->
            ( "protocol",
              "invalid_input",
              [],
              Some
                ("Check the input fields: " ^ strip_period message
               ^ ". Example: claim=\"Deploys go out on Tuesdays.\", beliefId=1. See the tool \
                  schema for valid values.") )
        | State | Conflict ->
            ( "domain",
              "invalid_state",
              [],
              Some "Inspect the belief and choose an active id; for example beliefId=1." )
        | Invariant -> ("system", "system_error", [], None)
      in
      failure ~kind ~code:tool_code
        ~next:(Option.value next ~default:default_next)
        ?recovery
        (Option.value summary ~default:message)
        message

(** Schema problems and blank strings, reported together with a valid example. *)
let invalid_input (schema : Json_schema.t) input =
  let blank =
    List.filter_map
      (fun (name, value) ->
        if Json.is_text value && Text.is_blank (Json.to_text value) then
          Some (name ^ ": must not be empty")
        else None)
      (Json.fields input)
  in
  match Json_schema.validate schema input @ blank with
  | [] -> None
  | problems ->
      let message = Text.concat "; " problems in
      let example (name, (property : Json_schema.t)) =
        if not (List.mem name schema.required || name = "beliefId" || Json.has input name) then None
        else
          let value =
            match property.enum with
            | first :: _ -> first
            | [] -> (
                match (Json_schema.kind_name property, name) with
                | ("integer" | "number"), _ -> Json.int 1
                | "array", _ -> Json.list Json.int [ 1; 2 ]
                | _, "query" -> Json.text "deployment schedule"
                | _, "claim" -> Json.text "Deploys go out on Tuesdays."
                | _ -> Json.text "example")
          in
          Some (name, value)
      in
      Some
        (failure ~kind:"protocol" ~code:"invalid_input" "Invalid tool input." message
           ~recovery:
             ("Check " ^ message ^ ". Valid input example: "
             ^ Json.print (Json.record (List.filter_map example schema.properties))
             ^ ". For action-specific fields, inspect the tool schema."))

(** Runs a handler on validated input; every exception becomes a failure result. *)
let guard schema input ~summary run =
  match invalid_input schema input with
  | Some failure -> failure
  | None -> ( try run () with error -> of_exn ~summary error)
