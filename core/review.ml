(** Portfolio views derived at read time: list, flags, log, status, trends, duplicates. *)

open Kinds

let grace_ms = 7. *. Belief.day_ms
let default_limit = 20.

(* {1 List} *)

let sql_list = Store.select "superseded_by IS NULL ORDER BY id LIMIT ?"
let sql_list_topic = Store.select "superseded_by IS NULL AND topic = ? ORDER BY id LIMIT ?"

let list db ~topic ~limit ~now =
  match topic with
  | None -> Db.all db sql_list [ Db.of_real limit ] (Belief.of_row ~now)
  | Some topic ->
      Db.all db sql_list_topic [ Db.of_text topic; Db.of_real limit ] (Belief.of_row ~now)

(* {1 Flags} *)

type flagged = { belief : Belief.t; reasons : flag list; priority : float; depth : int }

let c_from = Db.col 0 "id"
let c_to = Db.col 1 "superseded_by"

(* True for every value but NULL. Unlike IS NOT NULL, a range makes SQLite use the index on this
   column, where it finds a few superseded beliefs without reading the others. *)
let is_rarely_superseded = "superseded_by >= -9223372036854775808"
let c_few = Db.col 0 "few"

(** The condition for superseded beliefs that is quicker here: many are found faster by reading
    everything in order. Both counts come from an index. *)
let is_superseded db =
  let few =
    Db.one db
      "SELECT 4 * (SELECT COUNT(*) FROM beliefs WHERE superseded_by IS NOT NULL) < (SELECT \
       COUNT(*) FROM beliefs) AS few"
      []
      (fun row -> Db.int row c_few = 1)
  in
  if few = Some true then is_rarely_superseded else "superseded_by IS NOT NULL"

(** Size of every supersession-connected component; ids outside of any have size 1. *)
let component_sizes db ~corrections_only =
  let parent = Tbl.create () and size = Tbl.create () in
  let rec root id =
    match Tbl.find parent id with
    | None -> id
    | Some up ->
        let top = root up in
        if top <> up then Tbl.set parent id top;
        top
  in
  let size_of id = Option.value (Tbl.find size id) ~default:1 in
  Db.iter db
    ("SELECT id, superseded_by FROM beliefs WHERE " ^ is_superseded db
    ^
    if corrections_only then " AND (superseded_reason = 'corrected' OR superseded_reason IS NULL)"
    else "")
    []
    (fun row ->
      let a = root (Db.int row c_from) and b = root (Db.int row c_to) in
      if a <> b then (
        let large, small = if size_of a < size_of b then (b, a) else (a, b) in
        Tbl.set size large (size_of large + size_of small);
        Tbl.set parent small large));
  fun id -> size_of (root id)

let priority freshness reasons =
  let stacked = List.fold_left (fun sum flag -> sum +. flag_weight flag) 0. reasons in
  (1. -. freshness) *. Num.min 1.5 stacked

let sql_active = Store.select "superseded_by IS NULL ORDER BY id"

let flags db ~now =
  let beliefs = Db.all db sql_active [] (Belief.of_row ~now) in
  let total = List.length beliefs in
  let in_category = Tbl.create () in
  let count category = Option.value (Tbl.find in_category (category_name category)) ~default:0 in
  List.iter
    (fun (belief : Belief.t) ->
      Tbl.set in_category (category_name belief.category) (count belief.category + 1))
    beliefs;
  let depth = component_sizes db ~corrections_only:false in
  let corrections = component_sizes db ~corrections_only:true in
  let reasons (belief : Belief.t) =
    let settled = now -. belief.created_at >= grace_ms in
    let weak = match belief.source with Distilled | Inferred -> true | _ -> false in
    List.filter_map
      (fun (applies, flag) -> if applies then Some flag else None)
      [
        (belief.freshness < 0.4, Stale);
        (belief.freshness >= 0.4 && belief.freshness < 0.7, Fading_freshness);
        (settled && belief.evidence = 1, Single_evidence);
        (corrections belief.id > 2, Unstable);
        (settled && weak, Low_trust);
        (settled && total >= 5 && count belief.category <= 1, Gap);
      ]
  in
  let due (belief : Belief.t) =
    match belief.deferred_until with None -> true | Some until -> until <= now
  in
  List.filter_map
    (fun (belief : Belief.t) ->
      if not (due belief) then None
      else
        match reasons belief with
        | [] -> None
        | reasons ->
            Some
              {
                belief;
                reasons;
                priority = priority belief.freshness reasons;
                depth = depth belief.id;
              })
    beliefs
  |> List.stable_sort (fun a b -> Recall.descending a.priority b.priority)

(* {1 Log} *)

type entry = { id : int; kind : string; at : float; claim : string }

let c_id = Db.col 0 "id"
let c_claim = Db.col 1 "claim"
let c_evidence = Db.col 2 "evidence"
let c_created = Db.col 3 "created_at"
let c_verified = Db.col 4 "verified_at"
let c_superseded = Db.col 5 "superseded_by"
let c_reason = Db.col 6 "superseded_reason"
let c_deferred = Db.col 7 "deferred_until"

let log db ~limit =
  let merge_targets = Tbl.create () in
  Db.iter db
    "SELECT superseded_by AS id FROM beliefs WHERE superseded_by IS NOT NULL GROUP BY \
     superseded_by HAVING COUNT(*) > 1"
    []
    (fun row -> Tbl.set merge_targets (Db.int row c_id) ());
  Db.all db
    "SELECT id, claim, evidence, created_at, verified_at, superseded_by, superseded_reason, \
     deferred_until FROM beliefs ORDER BY MAX(created_at, verified_at) DESC, id DESC LIMIT ?"
    [ Db.of_real limit ]
    (fun row ->
      let id = Db.int row c_id in
      let created = Db.real row c_created and verified = Db.real row c_verified in
      let kind =
        match (Db.int_opt row c_superseded, Db.text_opt row c_reason) with
        | Some _, Some "corrected" -> "revised"
        | Some _, Some reason when reason <> "" -> reason
        | Some target, _ ->
            if target = id then "forgotten"
            else if Tbl.mem merge_targets target then "merged"
            else "revised"
        | None, _ ->
            if Db.real_opt row c_deferred <> None then "deferred"
            else if Db.int row c_evidence > 1 && verified > created then "confirmed"
            else "remembered"
      in
      { id; kind; at = Num.max created verified; claim = Db.text row c_claim })

(* {1 Status} *)

type status = {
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

let c_total = Db.col 0 "id"
let s_certainty = Db.col 0 "certainty"
let s_evidence = Db.col 1 "evidence"
let s_source = Db.col 2 "source"
let s_category = Db.col 3 "category"
let s_verified = Db.col 4 "verified_at"
let s_created = Db.col 5 "created_at"

let source_index = function Explicit -> 0 | Observed -> 1 | Distilled -> 2 | Inferred -> 3

let category_index = function
  | Preference -> 0
  | Fact -> 1
  | Procedure -> 2
  | Capability -> 3
  | Custom -> 4

let strength_index : strength -> int = function Strong -> 0 | Fading -> 1 | Faint -> 2
let bump counts index = counts.(index) <- counts.(index) + 1
let tally counts index keys = List.map (fun key -> (key, counts.(index key))) keys
let c_only_claim = Db.col 0 "claim"

let prefix_counts db =
  let counts = Tbl.create () in
  Db.iter db "SELECT claim FROM beliefs WHERE superseded_by IS NULL ORDER BY id" [] (fun row ->
      let prefix =
        match Text.before_colon (Db.text row c_only_claim) with
        | Some prefix -> Text.trim prefix
        | None -> "(none)"
      in
      Tbl.set counts prefix (1 + Option.value (Tbl.find counts prefix) ~default:0));
  List.map
    (fun prefix ->
      (prefix, Option.value (Tbl.find counts prefix) ~default:0, Text.sort_key prefix))
    (Tbl.keys counts)
  |> List.stable_sort (fun (_, m, a) (_, n, b) -> if m <> n then n - m else Text.compare_keys a b)
  |> List.map (fun (prefix, count, _) -> (prefix, count))

let status db ~by_prefix ~now =
  let total =
    Option.value ~default:0
      (Db.one db "SELECT COUNT(*) AS id FROM beliefs" [] (fun row -> Db.int row c_total))
  in
  let strengths = Array.make 3 0 and sources = Array.make 4 0 and categories = Array.make 5 0 in
  let certainties = Array.make 5 0 and evidences = Array.make 4 0 in
  let active = ref 0 and unconfirmed = ref 0 in
  let sums = [| 0.; 0. |] in
  Db.iter db
    "SELECT certainty, evidence, source, category, verified_at, created_at FROM beliefs WHERE \
     superseded_by IS NULL ORDER BY id"
    []
    (fun row ->
      let certainty = Db.real row s_certainty and evidence = Db.int row s_evidence in
      incr active;
      bump strengths (strength_index (Belief.tier certainty));
      bump sources (source_index (Belief.source_at row s_source));
      bump categories (category_index (Belief.category_at row s_category));
      bump certainties
        (if certainty >= 0.9 then 4
         else if certainty >= 0.7 then 3
         else if certainty >= 0.5 then 2
         else if certainty >= 0.3 then 1
         else 0);
      bump evidences (if evidence >= 10 then 3 else if evidence >= 4 then 2 else if evidence >= 2 then 1 else 0);
      sums.(0) <- sums.(0) +. certainty;
      sums.(1) <-
        sums.(1) +. Belief.freshness ~now ~verified_at:(Db.real row s_verified) ~evidence;
      if evidence = 1 && now -. Db.real row s_created < grace_ms then incr unconfirmed);
  let active = !active in
  let share value = if active = 0 then 0. else value /. float_of_int active in
  let bands counts names = List.mapi (fun index name -> (name, counts.(index))) names in
  {
    active;
    total;
    unconfirmed = !unconfirmed;
    integrity = share (float_of_int strengths.(0)) *. 100.;
    strengths = tally strengths strength_index [ Strong; Fading; Faint ];
    by_source = tally sources source_index Kinds.sources;
    by_category = tally categories category_index Kinds.categories;
    certainty_bands = bands certainties [ "veryLow"; "low"; "moderate"; "high"; "veryHigh" ];
    evidence_bands = bands evidences [ "single"; "few"; "moderate"; "strong" ];
    average_certainty = share sums.(0);
    average_freshness = share sums.(1);
    prefixes = (if by_prefix then Some (prefix_counts db) else None);
  }

(* {1 Trends} *)

type trends = {
  growing : (string * int) list;
  alerts : string list;
  revised_high_certainty : int;
  repeatedly_revised : int;
}

let t_id = Db.col 0 "id"
let t_target = Db.col 1 "superseded_by"
let t_reason = Db.col 2 "superseded_reason"
let t_certainty = Db.col 3 "certainty"
let g_category = Db.col 0 "category"
let g_count = Db.col 1 "total"

let trends db =
  let superseded =
    Db.all db
      ("SELECT id, superseded_by, superseded_reason, certainty FROM beliefs WHERE " ^ is_superseded db
     ^ " ORDER BY +id")
      []
      (fun row ->
        (Db.int row t_id, Db.int row t_target, Db.text_opt row t_reason, Db.real row t_certainty))
  in
  let fan_in = Tbl.create () in
  let incoming id = Option.value (Tbl.find fan_in id) ~default:0 in
  List.iter (fun (_, target, _, _) -> Tbl.set fan_in target (incoming target + 1)) superseded;
  let corrections =
    List.filter
      (fun (id, target, reason, _) ->
        match reason with
        | Some reason -> reason = "corrected"
        | None -> target <> id && incoming target <= 1)
      superseded
  in
  let predecessor = Tbl.create () in
  List.iter (fun (id, target, _, _) -> Tbl.set predecessor target id) corrections;
  let is_superseded = Tbl.create () in
  List.iter (fun (id, _, _, _) -> Tbl.set is_superseded id ()) superseded;
  (* A foreign target may be missing altogether. *)
  let exists id =
    Option.is_some
      (Db.one db "SELECT id FROM beliefs WHERE id = ?" [ Db.of_int id ] (fun row -> Db.int row t_id))
  in
  let repeatedly =
    List.filter
      (fun target ->
        (not (Tbl.mem is_superseded target))
        && (match Tbl.find predecessor target with
           | Some id -> Tbl.mem predecessor id
           | None -> false)
        && exists target)
      (Tbl.keys predecessor)
  in
  let high = List.length (List.filter (fun (_, _, _, c) -> c >= 0.8) corrections) in
  {
    growing =
      Db.all db
        "SELECT category, COUNT(*) AS total FROM beliefs WHERE superseded_by IS NULL GROUP BY \
         category ORDER BY total DESC, MIN(id) ASC LIMIT 3"
        []
        (fun row -> (Db.text row g_category, Db.int row g_count));
    alerts = (if high > 0 then [ "High-certainty beliefs have required revision." ] else []);
    revised_high_certainty = high;
    repeatedly_revised = List.length repeatedly;
  }

(* {1 Duplicates} *)

type pair = { a : int; b : int; claim_a : string; claim_b : string; similarity : float }

let d_embedding = Db.col 2 "embedding"

(** The best pairs so far. Once a moderate [limit] of them is known, weaker ones stop counting. *)
module Best = struct
  type t = { limit : int; mutable pairs : pair list; mutable size : int; mutable floor : float }

  (* A negative limit counts from the end, so then every pair matters. *)
  let create limit = { limit; pairs = []; size = 0; floor = Proximity.threshold }

  let order x y =
    match Recall.descending x.similarity y.similarity with
    | 0 -> if x.a <> y.a then Int.compare x.a y.a else Int.compare x.b y.b
    | order -> order

  let sorted best = Slice.first best.limit (List.stable_sort order best.pairs)

  let add best pair =
    best.pairs <- pair :: best.pairs;
    best.size <- best.size + 1;
    if best.limit > 0 && best.limit < 1_000_000 && best.size >= (2 * best.limit) + 64 then (
      best.pairs <- List.rev (sorted best);
      best.size <- best.limit;
      best.floor <- (List.hd best.pairs).similarity)
end

(** Adds every pair of [group] whose similarity reaches [best.floor]. {!Pairs} may report a few
    that do not; what counts is the exact comparison here. *)
let join group best ~is_hidden =
  let group = Array.of_list group in
  let compare_exactly earlier later =
    let a, claim_a, vector = group.(earlier) and b, claim_b, other = group.(later) in
    let similarity = Vec.similarity vector other in
    if similarity >= best.Best.floor && not (is_hidden a b) then
      Best.add best { a; b; claim_a; claim_b; similarity }
  in
  let count = Array.length group in
  if count <= 24 then
    for later = 1 to count - 1 do
      for earlier = 0 to later - 1 do
        compare_exactly earlier later
      done
    done
  else
    Pairs.near
      (Array.map (fun (_, _, vector) -> vector) group)
      ~floor:(fun () -> best.Best.floor)
      compare_exactly

let duplicates db ~cross_entity ~limit ~now =
  let groups = Tbl.create () in
  Db.iter db
    "SELECT id, claim, embedding FROM beliefs WHERE superseded_by IS NULL ORDER BY id" []
    (fun row ->
      let claim = Db.text row c_claim in
      let entity =
        if cross_entity then ""
        else match Text.before_colon claim with Some entity -> Text.normalize entity | None -> ""
      in
      let vector =
        match Db.vec row d_embedding with
        | Some vector -> vector
        | None -> Embedding.of_tokens (Text.tokens claim)
      in
      let member = (Db.int row c_id, claim, vector) in
      Tbl.set groups entity (member :: Option.value (Tbl.find groups entity) ~default:[]));
  let hidden = Tbl.create () in
  let key a b = string_of_int a ^ ":" ^ string_of_int b in
  Db.iter db
    "SELECT belief_a AS id, belief_b AS superseded_by FROM dismissals WHERE resurface_after > ?"
    [ Db.of_real now ]
    (fun row -> Tbl.set hidden (key (Db.int row c_from) (Db.int row c_to)) ());
  let is_hidden a b = Tbl.mem hidden (key a b) in
  let best = Best.create limit in
  if limit <> 0 then
    List.iter
      (fun entity ->
        Option.iter
          (fun group -> join (List.rev group) best ~is_hidden)
          (Tbl.find groups entity))
      (Tbl.keys groups);
  Best.sorted best

(* {1 Detail} *)

type detail = {
  belief : Belief.t;
  successor : int option;
  depth : int;
  proximity : Proximity.near list;
  previous_claim : string option;
}

let detail db id ~now =
  match Store.find db id ~now with
  | None -> None
  | Some belief ->
      let lineage = Store.lineage db id ~now in
      let active = Belief.is_active belief in
      let replaced (entry : Belief.t) = entry.superseded_by = Some belief.id in
      Some
        ( {
            belief;
            successor = (if active then None else Store.active_successor db id);
            depth = List.length lineage;
            proximity = (if active then Proximity.near db id ~now else []);
            previous_claim =
              Option.map (fun (entry : Belief.t) -> entry.claim) (List.find_opt replaced lineage);
          },
          lineage )
