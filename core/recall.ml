(** Hybrid recall: full-text ranks fused with hashed-embedding similarity. *)

type options = {
  topic : string option option;  (** [Some None]: only beliefs without one *)
  category : Kinds.category option;
  source : Kinds.source option;
  prefix : string option;
  raw_fts : bool;
  limit : int;
  min_score : float;
}

let defaults =
  {
    topic = None;
    category = None;
    source = None;
    prefix = None;
    raw_fts = false;
    limit = 20;
    min_score = 0.01;
  }

type hit = {
  belief : Belief.t;
  lexical_rank : int option;
  semantic_rank : int;
  lexical_rrf : float;
  semantic_rrf : float;
  similarity : float;
  weight : float;
  score : float;
}

let candidate_cap = 300
let c_id = Db.col 0 "id"
let c_claim = Db.col 1 "claim"
let c_embedding = Db.col 14 "embedding"

(* {1 Token weights} *)

type weights = {
  table : (string, float) Tbl.t;
  informative : string list;
  common_only : bool;  (** only corpus-wide terms matched *)
}

let weight_of weights token =
  match Tbl.find weights.table token with Some weight -> weight | None -> 1.

(* Leaving out a few superseded beliefs is quicker than looking up every match. Otherwise FTS stays
   the outer loop, and the covering index answers "active?" without touching wide rows. *)
let from_active_matches ~few =
  if few then
    " FROM beliefs_fts WHERE beliefs_fts MATCH ? AND rowid NOT IN (SELECT id FROM beliefs WHERE "
    ^ Store.is_rarely_superseded ^ ")"
  else
    " FROM beliefs_fts CROSS JOIN beliefs INDEXED BY beliefs_active_idx ON beliefs.id = \
     beliefs_fts.rowid WHERE beliefs_fts MATCH ? AND beliefs.superseded_by IS NULL"

let sql_frequency ~few = "SELECT COUNT(*) AS id" ^ from_active_matches ~few

let sql_ranked ~few =
  "SELECT beliefs_fts.rowid AS id" ^ from_active_matches ~few ^ " ORDER BY bm25(beliefs_fts) LIMIT ?"

let count db sql arguments =
  Option.value ~default:0 (Db.one db sql arguments (fun row -> Db.int row c_id))

let weigh db tokens ~few =
  let table = Tbl.create () in
  List.iter (fun token -> Tbl.set table token 1.) tokens;
  let total = count db "SELECT COUNT(*) AS id FROM beliefs WHERE superseded_by IS NULL" [] in
  let measured =
    List.map
      (fun token ->
        let frequency = count db (sql_frequency ~few) [ Db.of_text (token ^ "*") ] in
        (* Corpus-wide means at least twenty documents and at most one exception. *)
        let common = total >= 20 && frequency >= total - 1 in
        let ratio = float_of_int (total + 1) /. float_of_int (frequency + 1) in
        Tbl.set table token (Num.log (1. +. ratio));
        (token, common, frequency > 0))
      (Tbl.keys table)
  in
  let exists predicate = List.exists predicate measured in
  {
    table;
    informative = List.filter_map (fun (t, common, _) -> if common then None else Some t) measured;
    common_only =
      exists (fun (_, common, found) -> common && found)
      && not (exists (fun (_, common, found) -> found && not common));
  }

(* {1 Candidates} *)

let quote text = "\"" ^ Text.replace_all text "\"" "\"\"" ^ "\""

(** Best rank of every belief over phrase, all-words and any-prefix searches. *)
let lexical_ranks db tokens literal ~few =
  let phrase = quote (Text.concat " " tokens) in
  let words = Text.concat " " (List.map quote (Text.words literal)) in
  let prefixes = Text.concat " OR " (List.map (fun token -> quote token ^ "*") tokens) in
  let ranks = Tbl.create () in
  let search expression =
    match
      Db.all db (sql_ranked ~few)
        [ Db.of_text expression; Db.of_int candidate_cap ]
        (fun row -> Db.int row c_id)
    with
    | ids ->
        List.iteri
          (fun index id ->
            match Tbl.find ranks id with
            | Some best when best <= index + 1 -> ()
            | _ -> Tbl.set ranks id (index + 1))
          ids
    (* Text the search syntax cannot express matches nothing; a failing database must not pass
       for that. *)
    | exception error when Fault.is_own error -> if Fault.is_storage error then Fault.rethrow error
  in
  search phrase;
  if words <> phrase then search words;
  search prefixes;
  ranks

let exact_ranks db expression ~query =
  match
    Db.all db "SELECT rowid AS id FROM beliefs_fts WHERE beliefs_fts MATCH ? ORDER BY bm25(beliefs_fts)"
      [ Db.of_text expression ]
      (fun row -> Db.int row c_id)
  with
  | ids ->
      let ranks = Tbl.create () in
      List.iteri (fun index id -> Tbl.set ranks id (index + 1)) ids;
      ranks
  | exception error when Fault.is_storage error -> Fault.rethrow error
  | exception error when Fault.is_own error ->
      Fault.raise_ Validation ("Invalid FTS query " ^ Json.print (Json.text query) ^ ".")

let with_embedding = "SELECT " ^ Belief.columns ^ ", embedding FROM beliefs WHERE "

(* The unary plus keeps the planner on the primary key. *)
let sql_candidates =
  with_embedding ^ "+superseded_by IS NULL AND id IN (SELECT value FROM json_each(?))"

let candidate ~now row = (Belief.of_row ~now row, Db.vec row c_embedding)

let load db ids ~now =
  match ids with
  | [] -> []
  | _ ->
      Db.all db sql_candidates
        [ Db.of_text ("[" ^ Text.concat "," (List.map string_of_int ids) ^ "]") ]
        (candidate ~now)

(** A word prepared for {!is_near}: its characters as a set, folded into 32 bits. *)
type word = { text : string; length : int; letters : int }

let word text =
  let length = Text.length text and letters = ref 0 in
  for index = 0 to length - 1 do
    letters := !letters lor (1 lsl (Text.code text index land 31))
  done;
  { text; length; letters = !letters }

let rec at_most count bits = bits = 0 || (count > 0 && at_most (count - 1) (bits land (bits - 1)))

(** Bounded edit distance, used only when full-text search finds nothing. *)
let is_near a b =
  let shortest = if a.length < b.length then a.length else b.length in
  let longest = a.length + b.length - shortest in
  let bound = if longest >= 8 then 2 else 1 in
  shortest >= 4
  && longest - shortest <= bound
  (* One edit removes at most one character from the set and adds at most one. *)
  && at_most (2 * bound) (a.letters lxor b.letters)
  &&
  let previous = ref (Array.init (b.length + 1) Fun.id) in
  for i = 1 to a.length do
    let current = Array.make (b.length + 1) i and above = !previous in
    for j = 1 to b.length do
      let substituted =
        above.(j - 1) + if Text.code a.text (i - 1) = Text.code b.text (j - 1) then 0 else 1
      in
      let edited = 1 + if current.(j - 1) < above.(j) then current.(j - 1) else above.(j) in
      current.(j) <- (if substituted < edited then substituted else edited)
    done;
    previous := current
  done;
  !previous.(b.length) <= bound

(* Claims share most of their words, so every distinct word is compared only once. *)
let near_matches db tokens =
  let known = Tbl.create () and tokens = List.map word tokens in
  let shortest = List.fold_left (fun least token -> min least token.length) max_int tokens in
  let longest = List.fold_left (fun most token -> max most token.length) 0 tokens in
  let is_near_any text =
    match Tbl.find known text with
    | Some near -> near
    | None ->
        let candidate = word text in
        let near = List.exists (is_near candidate) tokens in
        Tbl.set known text near;
        near
  in
  let shortest = Int.max 4 (shortest - 2) and longest = longest + 2 in
  Db.all db "SELECT id, claim FROM beliefs WHERE superseded_by IS NULL ORDER BY id" [] (fun row ->
      if Text.has_token (Db.text row c_claim) ~shortest ~longest is_near_any then
        Some (Db.int row c_id)
      else None)
  |> List.filter_map Fun.id

(** [leads tokens claim]: the entity before the claim's colon opens the query. *)
let leads tokens claim =
  match Text.before_colon claim with
  | None -> false
  | Some entity ->
      let rec opens entity tokens =
        match (entity, tokens) with
        | [], _ -> true
        | (word : string) :: entity, token :: tokens -> word = token && opens entity tokens
        | _ :: _, [] -> false
      in
      let entity = Text.tokens entity in
      not (List.is_empty entity) && opens entity tokens

(* In ASCII claims the index and {!Text.tokens} agree on the first word. Elsewhere they may not
   ("Müller" is one word there and two here), so those claims are read. *)
let sql_entities =
  "SELECT beliefs.id AS id, beliefs.claim AS claim FROM beliefs_fts CROSS JOIN beliefs ON \
   beliefs.id = beliefs_fts.rowid WHERE beliefs_fts MATCH ? AND superseded_by IS NULL"

let sql_foreign_entities =
  "SELECT id, claim FROM beliefs WHERE superseded_by IS NULL AND " ^ Belief.has_foreign_entity

let entity_matches db tokens =
  match tokens with
  | [] -> []
  | first :: _ ->
      let leading sql arguments =
        Db.all db sql arguments (fun row ->
            if leads tokens (Db.text row c_claim) then Some (Db.int row c_id) else None)
        |> List.filter_map Fun.id
      in
      leading sql_entities [ Db.of_text ("^" ^ quote first) ] @ leading sql_foreign_entities []

(* {1 Ranking} *)

let evidence_floor evidence = 1. -. Num.exp (-.float_of_int evidence /. 5.)

let recall_weight (belief : Belief.t) =
  belief.certainty *. Num.max belief.freshness (evidence_floor belief.evidence)

let descending (a : float) (b : float) = if a > b then -1 else if a < b then 1 else 0
let reciprocal rank = 1. /. float_of_int (10 + rank)

let fuse vector ranks candidates ~min_score =
  let scored =
    List.map
      (fun ((belief : Belief.t), embedding) -> (belief, match embedding with Some other -> Vec.similarity vector other | None -> 0.))
      candidates
    |> List.stable_sort (fun ((a : Belief.t), sa) ((b : Belief.t), sb) ->
           match descending sa sb with 0 -> Int.compare a.id b.id | order -> order)
  in
  List.mapi
    (fun index ((belief : Belief.t), similarity) ->
      let lexical_rank = Tbl.find ranks belief.id in
      let lexical_rrf = match lexical_rank with None -> 0. | Some rank -> reciprocal rank in
      let semantic_rrf = reciprocal (index + 1) in
      let weight = recall_weight belief in
      {
        belief;
        lexical_rank;
        semantic_rank = index + 1;
        lexical_rrf;
        semantic_rrf;
        similarity;
        weight;
        score = (lexical_rrf +. semantic_rrf) *. weight;
      })
    scored
  |> List.filter (fun hit -> hit.score >= min_score)
  |> List.stable_sort (fun a b ->
         match descending a.score b.score with 0 -> Int.compare a.belief.id b.belief.id | order -> order)
  |> Slice.take candidate_cap

(** Weighted share of query tokens opening a word of the claim, plus similarity. *)
let signal weights tokens =
  let total =
    List.fold_left (fun sum token -> sum +. weight_of weights token) 1e-9 (Tbl.keys weights.table)
  in
  let weighted = List.map (fun token -> (token, weight_of weights token)) tokens in
  fun hit ->
    let words = Text.normalize hit.belief.claim in
    let covered =
      List.fold_left
        (fun sum (token, weight) -> if Text.opens_word words token then sum +. weight else sum)
        0. weighted
    in
    (covered /. total) +. Num.max 0. hit.similarity

type ranked = { hit : hit; signal : float; leads : bool }

let by_relevance a b =
  match compare b.leads a.leads with
  | 0 -> (
      match descending a.signal b.signal with
      | 0 -> (
          match descending a.hit.score b.hit.score with
          | 0 -> Int.compare a.hit.belief.id b.hit.belief.id
          | order -> order)
      | order -> order)
  | order -> order

(* With only common terms, similarity would merely promote hash collisions. *)
let by_lexical_rank a b =
  match compare b.leads a.leads with
  | 0 -> (
      match (a.hit.lexical_rank, b.hit.lexical_rank) with
      | Some x, Some y when x <> y -> x - y
      | Some _, None -> -1
      | None, Some _ -> 1
      | _ -> Int.compare a.hit.belief.id b.hit.belief.id)
  | order -> order

let accepts options (belief : Belief.t) =
  let same wanted actual = match wanted with None -> true | Some value -> value = actual in
  (match options.topic with None -> true | Some wanted -> wanted = belief.topic)
  && same options.category belief.category
  && same options.source belief.source
  &&
  match options.prefix with
  | None -> true
  | Some prefix ->
      Text.starts_with (Text.lowercase (Text.trim_start belief.claim)) (Text.lowercase prefix)

type outcome = { hits : hit list; common_only : bool }

let nothing = { hits = []; common_only = false }

let search db query options ~now =
  let phrase = if options.raw_fts then None else Text.quoted (Text.trim query) in
  let text = Option.value phrase ~default:query in
  let leading = Text.tokens text in
  let tokens = Aliases.expand db leading in
  let exact =
    match phrase with
    | Some inner -> Some (exact_ranks db (quote inner) ~query)
    | None -> if options.raw_fts then Some (exact_ranks db query ~query) else None
  in
  if List.is_empty tokens then nothing
  else
    let few = Store.has_few_superseded db in
    let weights = weigh db tokens ~few in
    let ranks, extra =
      match exact with
      | Some ranks -> (ranks, [])
      | None ->
          let searched =
            if not (List.is_empty weights.informative) && not weights.common_only then weights.informative
            else tokens
          in
          let ranks = lexical_ranks db searched text ~few in
          let near = if Tbl.size ranks = 0 then near_matches db tokens else [] in
          (ranks, near @ entity_matches db leading)
    in
    let ids = Tbl.keys ranks @ List.filter (fun id -> not (Tbl.mem ranks id)) extra in
    match List.filter (fun (belief, _) -> accepts options belief) (load db ids ~now) with
    | [] -> nothing
    | candidates ->
        let vector = Embedding.of_tokens ~weight:(weight_of weights) (Text.tokens query) in
        let signal = signal weights tokens in
        let ranked =
          List.map
            (fun hit ->
              {
                hit;
                signal = signal hit;
                leads = (match exact with None -> leads leading hit.belief.claim | Some _ -> false);
              })
            (fuse vector ranks candidates ~min_score:options.min_score)
        in
        let best = List.fold_left (fun best entry -> Num.max best entry.signal) 0. ranked in
        let cutoff = best *. 0.55 in
        let relevant =
          match exact with
          | Some _ -> ranked
          | None ->
              List.filter
                (fun entry -> entry.leads || weights.common_only || entry.signal >= cutoff)
                ranked
        in
        let order = if weights.common_only then by_lexical_rank else by_relevance in
        let limit = if weights.common_only then min options.limit 3 else options.limit in
        {
          hits =
            List.map (fun entry -> entry.hit)
              (Slice.first limit (List.stable_sort order relevant));
          common_only = weights.common_only;
        }
