open Codex_engine

type t = Db.t
type error = Fault.code = Conflict | Invariant | Not_found | State | Validation

exception Error = Fault.Codex
exception Storage = Fault.Storage
exception Refused = Fault.Other

let given now = match now with Some now -> now | None -> Clock.now ()

(* {1 Databases} *)

let refusing run =
  match run () with
  | value -> value
  | exception Opening.Refused { message; _ } -> raise (Refused message)

(* SQLite and the system would stop reading at the NUL and take another file. *)
let refusing_nul path = if String.contains path '\000' then raise (Refused "a path must not contain NUL")

let open_ path =
  refusing_nul path;
  let db = refusing (fun () -> fst (Opening.create path)) in
  (* A connection that stays open reads the same pages again and again. *)
  Db.exec db "PRAGMA cache_size=-32000";
  db

let close = Db.close
let with_open path run = Opening.closing (open_ path) run

let with_snapshot path run =
  refusing_nul path;
  if path = Opening.memory then with_open path run else refusing (fun () -> Opening.read path run)

let transaction = Db.transaction

(* {1 Beliefs} *)

type source = Kinds.source = Explicit | Observed | Distilled | Inferred
type category = Kinds.category = Preference | Fact | Procedure | Capability | Custom

type belief = Belief.t = {
  id : int;
  claim : string;
  normalized : string;
  certainty : float;
  evidence : int;
  source : source;
  category : category;
  created_at : float;
  verified_at : float;
  superseded_by : int option;
  provenance : string option;
  origins : string list;
  deferred_until : float option;
  topic : string option;
  freshness : float;
}

type near = Proximity.near = { belief : belief; similarity : float }

(* {1 Writing} *)

type remembered = Remember.result = { belief : belief; duplicate : bool; proximity : near list }

let remember db ?now ?certainty ?provenance ?topic ?(allow_duplicate = false) ?(proximity = true)
    ~source ~category claim =
  Remember.run db
    { claim; source; category; certainty; provenance; topic; allow_duplicate }
    ~proximity ~now:(given now)

let confirm db ?now ?provenance id = Revise.confirm db id ~provenance ~now:(given now)

type corrected = Revise.corrected = { belief : belief; superseded_id : int; proximity : near list }

let correct db ?now ?source ?category ?certainty ?provenance ?topic ?(proximity = true) id claim =
  Revise.correct db id
    { claim; source; category; certainty; provenance; topic }
    ~proximity ~now:(given now)

let merge db ?now ?claim ?source ?category ?certainty ?provenance ?topic ?successor ids =
  Revise.merge db
    { ids; claim; source; category; certainty; provenance; topic; successor }
    ~now:(given now)

let defer db ?now ?provenance ~until id = Revise.defer db id ~until ~provenance ~now:(given now)

let forget db ?now ?provenance ?successor id =
  Revise.forget db id ~successor ~provenance ~now:(given now)

let delete = Revise.erase

type item = Remember.input = {
  claim : string;
  source : source;
  category : category;
  certainty : float option;
  provenance : string option;
  topic : string option;
  allow_duplicate : bool;
}

type imported_item = Import.item = {
  index : int;
  id : int option;
  duplicate : bool;
  error : string option;
}

type imported = Import.result = { committed : bool; dry_run : bool; items : imported_item list }

let import db ?now ?(dry_run = false) items =
  Import.run db items ~decode:Fun.id ~dry_run ~now:(given now)

type dismissal = Dismissal.t = {
  belief_a : int;
  belief_b : int;
  count : int;
  resurface_after : float;
}

let dismiss db ?now a b = Dismissal.record db a b ~now:(given now)

(* {1 Reading} *)

type hit = Recall.hit = {
  belief : belief;
  lexical_rank : int option;
  semantic_rank : int;
  lexical_rrf : float;
  semantic_rrf : float;
  similarity : float;
  weight : float;
  score : float;
}

let recall db ?now ?(limit = Recall.defaults.limit) ?(min_score = Recall.defaults.min_score) ?topic
    ?category ?source ?prefix ?(raw = false) query =
  let topic = Option.map Option.some topic in
  let options : Recall.options =
    { topic; category; source; prefix; raw_fts = raw; limit; min_score }
  in
  (Recall.search db query options ~now:(given now)).hits

let find db ?now id = Store.find db id ~now:(given now)

let list db ?now ?(limit = 20) ?topic () =
  Review.list db ~topic ~limit:(float_of_int limit) ~now:(given now)

let lineage db ?now id = Store.lineage db id ~now:(given now)

let proximity db ?now ?(limit = Proximity.default_limit) ?(threshold = Proximity.threshold) id =
  Proximity.list db id ~limit ~threshold ~now:(given now)

type flag = Kinds.flag = Stale | Fading_freshness | Single_evidence | Unstable | Low_trust | Gap

type flagged = Review.flagged = {
  belief : belief;
  reasons : flag list;
  priority : float;
  depth : int;
}

let flags db ?now () = Review.flags db ~now:(given now)

type entry = Review.entry = { id : int; kind : string; at : float; claim : string }

let log db ?(limit = 20) () = Review.log db ~limit:(float_of_int limit)

type strength = Kinds.strength = Strong | Fading | Faint

type status = Review.status = {
  active : int;
  total : int;
  unconfirmed : int;
  integrity : float;
  strengths : (strength * int) list;
  by_source : (source * int) list;
  by_category : (category * int) list;
  certainty_bands : (string * int) list;
  evidence_bands : (string * int) list;
  average_certainty : float;
  average_freshness : float;
  prefixes : (string * int) list option;
}

let status db ?now ?(by_prefix = false) () = Review.status db ~by_prefix ~now:(given now)

type trends = Review.trends = {
  growing : (string * int) list;
  alerts : string list;
  revised_high_certainty : int;
  repeatedly_revised : int;
}

let trends = Review.trends

type pair = Review.pair = {
  a : int;
  b : int;
  claim_a : string;
  claim_b : string;
  similarity : float;
}

let duplicates db ?now ?(limit = 20) ?(cross_entity = false) () =
  Review.duplicates db ~cross_entity ~limit ~now:(given now)

(* {1 Query aliases} *)

type alias = Aliases.t = { term : string; alias : string; created_at : float }

let add_alias db ?now term alias = Aliases.add db term alias ~now:(given now)
let remove_alias = Aliases.remove
let aliases = Aliases.list

(* {1 Tools for agents} *)

type tool = { name : string; description : string; input_schema : string; read_only : bool }

let tools =
  List.map
    (fun ({ name; description; schema; read_only; _ } : Tools.t) ->
      { name; description; input_schema = Json.print schema.json; read_only })
    Tools.all

let call_tool db ~name input =
  match List.find_opt (fun (tool : Tools.t) -> tool.name = name) Tools.all with
  | None -> raise (Refused ("Unknown tool: " ^ name))
  | Some tool ->
      let input =
        match Json.parse input with
        | input -> input
        | exception error when Codex_engine.Fault.is_own error -> raise (Refused (Fault.message error))
      in
      let answer = tool.run db input in
      let text = Json.print (Tool.to_json answer) in
      if Tool.is_ok answer then Ok text else Error text
