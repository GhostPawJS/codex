(** Human-readable rendering of tool results. *)

let squeeze claim = Text.collapse_spaces claim
let lines render list = Text.concat "" (List.map (fun item -> render item ^ "\n") list)
let id_line (belief : Belief.t) = string_of_int belief.id

let line ?(reasons = []) (b : Belief.t) =
  id_line b ^ "  " ^ squeeze b.claim ^ "  [" ^ Num.fixed2 b.certainty ^ " "
  ^ Kinds.source_name b.source ^ " "
  ^ Kinds.strength_name (Belief.strength b)
  ^ "]"
  ^ (match b.provenance with
    | Some origin when origin <> "" -> " provenance: " ^ origin
    | _ -> "")
  ^
  if List.is_empty reasons then ""
  else " flags: " ^ Text.concat "," (List.map Kinds.flag_name reasons)

let scalar json =
  if Json.is_number json then
    let value = Json.to_number json in
    if Num.is_integer value then Num.to_string value
    else Num.to_string (Num.round (value *. 100.) /. 100.)
  else Json.display json

(** Dotted key/value pairs of a nested record. *)
let rec flatten prefix json =
  if Json.is_array json then
    let item entry =
      if Json.is_object entry then
        Text.concat " " (List.map (fun (_, value) -> Json.display value) (Json.fields entry))
      else Json.display entry
    in
    let joined = Text.concat ", " (List.map item (Json.items json)) in
    [ (prefix, if joined = "" then "none" else joined) ]
  else if Json.is_object json then
    Slice.concat_map
      (fun (key, value) -> flatten (if prefix = "" then key else prefix ^ "." ^ key) value)
      (Json.fields json)
  else [ (prefix, scalar json) ]

let block pairs =
  let width = List.fold_left (fun width (key, _) -> max width (Text.length key)) 0 pairs in
  Text.concat "\n"
    (List.map (fun (key, value) -> Text.pad_end (key ^ ":") (width + 2) ^ value) pairs)

let excerpt claim length = Json.print (Json.text (Text.first length (squeeze claim)))

let pair (p : Review.pair) =
  "#" ^ string_of_int p.a ^ " #" ^ string_of_int p.b ^ " " ^ Num.fixed2 p.similarity ^ " "
  ^ excerpt p.claim_a 50 ^ " | " ^ excerpt p.claim_b 50

let status (s : Review.status) =
  "integrity "
  ^ Num.to_string (Num.round s.integrity)
  ^ "% of " ^ string_of_int s.active
  ^ " active beliefs (certainty >= 0.7 / active)\nnew, unconfirmed: " ^ string_of_int s.unconfirmed
  ^ " (single evidence, younger than 7 days; overlaps strength counts)\n"
  ^ block (flatten "" (Codec.status s))
  ^ "\n"

let view (view : Tool.view) ~summary ~quiet =
  let listing list ~id ~render =
    if quiet then lines id list
    else if List.is_empty list then summary ^ "\n"
    else lines render list
  in
  match view with
  | List beliefs -> listing beliefs ~id:id_line ~render:line
  | Flags flags ->
      listing flags
        ~id:(fun (f : Review.flagged) -> id_line f.belief)
        ~render:(fun f -> line ~reasons:f.reasons f.belief)
  | Log entries ->
      let id (e : Review.entry) = string_of_int e.id in
      listing entries ~id ~render:(fun e -> id e ^ "  " ^ e.kind ^ "  " ^ squeeze e.claim)
  | Duplicates pairs ->
      listing pairs
        ~id:(fun (p : Review.pair) -> string_of_int p.a ^ " " ^ string_of_int p.b)
        ~render:pair
  | Status _ | Trends _ when quiet -> ""
  | Status { prefixes = Some prefixes; _ } ->
      lines (fun (prefix, count) -> string_of_int count ^ " " ^ prefix) prefixes
  | Status s -> status s
  | Trends trends -> block (flatten "" (Codec.trends trends)) ^ "\n"

type context = {
  successor : int option;
  lineage : Belief.t list option;
  deferral : bool;
  nearest : Tool.nearest option;
  proximity : Proximity.near list;
  replaced : int option;
}

let bare =
  { successor = None; lineage = None; deferral = false; nearest = None; proximity = []; replaced = None }

let ids beliefs = Text.concat ", " (List.map id_line beliefs)

let card (b : Belief.t) context ~compact =
  let id = id_line b in
  let given label = function Some text when text <> "" -> [ (label, text) ] | _ -> [] in
  let pairs =
    [
      ("id", id);
      ("claim", squeeze b.claim);
      ("certainty", Num.fixed2 b.certainty);
      ("evidence", string_of_int b.evidence);
      ("source", Kinds.source_name b.source);
      ("category", Kinds.category_name b.category);
      ("display strength", Kinds.strength_name (Belief.strength b));
      ("integrity tier", Kinds.strength_name (Belief.integrity_tier b));
    ]
    @ (match b.topic with Some topic -> [ ("topic", topic) ] | None -> [])
    @ (if List.is_empty b.origins then [] else [ ("sources", Text.concat ", " b.origins) ])
    @ given "provenance" b.provenance
    @ (match b.superseded_by with
      | Some next ->
          let next = Option.value context.successor ~default:next in
          [ ("status", "superseded by " ^ string_of_int next) ]
      | None -> [])
    @ [ ("created", Dates.show b.created_at) ]
    @ (match context.lineage with Some lineage -> [ ("lineage", ids lineage) ] | None -> [])
    @
    match b.deferred_until with
    | Some until when context.deferral && until <> 0. -> [ ("deferred until", Dates.show until) ]
    | _ -> []
  in
  let hint =
    match context.nearest with
    | None -> ""
    | Some near ->
        let similarity = Num.fixed2 near.similarity in
        if compact then
          " near=#" ^ string_of_int near.id ^ " " ^ similarity ^ " " ^ excerpt near.claim 60
        else
          "nearest:   #" ^ string_of_int near.id ^ " "
          ^ Json.print (Json.text (squeeze near.claim))
          ^ " (similarity " ^ similarity ^ "; merge or confirm)\n"
  in
  let superseded =
    match context.replaced with
    | None -> ""
    | Some old ->
        if compact then " superseded=#" ^ string_of_int old
        else "superseded #" ^ string_of_int old ^ {js| → #|js} ^ id ^ "\n"
  in
  let nearby =
    if List.is_empty context.proximity then ""
    else "nearby:\n" ^ lines (fun (near : Proximity.near) -> line near.belief) context.proximity
  in
  if compact then block pairs ^ superseded ^ hint ^ "\n" ^ nearby
  else superseded ^ block pairs ^ "\n" ^ hint ^ nearby

let import (result : Import.result) ~summary ~quiet =
  let id (item : Import.item) = string_of_int (Option.value item.id ~default:0) in
  if quiet then lines id result.items
  else
    summary ^ "\n"
    ^ Text.concat "\n"
        (List.map
           (fun (item : Import.item) ->
             string_of_int item.index ^ ": " ^ id item ^ if item.duplicate then " (duplicate)" else "")
           result.items)
    ^ "\n"

(** Renders a successful result; [action] is the revision verb, if any. *)
let render (result : Tool.t) ~action ~input ~quiet ~compact =
  let summary = result.summary in
  let short id = if quiet then id ^ "\n" else summary ^ " (id " ^ id ^ ")\n" in
  let card belief context = if quiet then id_line belief ^ "\n" else card belief context ~compact in
  match result.body with
  | Clarify _ | Failure _ -> summary ^ "\n"
  | Success data | No_op data -> (
      match data with
      | Results hits ->
          view (List (List.map (fun (hit : Recall.hit) -> hit.belief) hits)) ~summary ~quiet
      | View v -> view v ~summary ~quiet
      | Imported batch -> import batch ~summary ~quiet
      | Remembered (r, nearest) -> card r.belief { bare with nearest; proximity = r.proximity }
      | Inspected (d, lineage) ->
          card d.belief
            {
              bare with
              successor = d.successor;
              lineage = Some lineage;
              deferral = true;
              proximity = d.proximity;
            }
      | Unchanged r -> card r.belief { bare with proximity = r.proximity }
      | Corrected r ->
          card r.belief { bare with replaced = Some r.superseded_id; proximity = r.proximity }
      | Merged (belief, _) -> card belief bare
      | Revised belief -> (
          match (action, belief.deferred_until) with
          | Some "defer", Some until when (not quiet) && until <> 0. ->
              "Deferred belief \"" ^ squeeze belief.claim ^ "\" until " ^ Dates.show until ^ ". (id "
              ^ id_line belief ^ ")\n"
          | _ -> short (id_line belief))
      | Retired _ -> short (Json.display (Json.get input "beliefId"))
      | Dismissed _ -> short (Json.display (Json.get input "beliefA")))
