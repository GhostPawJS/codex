(* Any sequence of writes, against a model of the belief store made of plain lists. *)

open Codex_engine
module Gen = Hunt.Prop.Gen

(* {1 Calls} *)

type source = Kinds.source = Explicit | Observed | Distilled | Inferred
type category = Kinds.category = Preference | Fact | Procedure | Capability | Custom

(* Few of everything, so that calls meet. Some of each is refused, but rarely: a refusal changes nothing. *)
type pick = int

let gen_pick = Gen.int_range 1 14

type words = string

let gen_words =
  Gen.oneof_list
    [
      "karo: tea"; "Karo:  TEA!"; "deploys on friday"; "deploys on fridays"; "Müller: kaffee"; "tea";
      "coffee"; "日本"; "x"; " ";
    ]

type origin = string

let gen_origin = Gen.oneof_list [ "chat"; "mail"; "a \"quoted\" one"; "" ]

type topic = string

let gen_topic = Gen.oneof_list_weighted [ (6, "home"); (6, "work"); (1, " ") ]

type share = float

let gen_share =
  Gen.(oneof_weighted [ (12, oneof_list [ 0.; 0.05; 0.3; 0.5; 0.75; 1. ]); (1, oneof_list [ 1.5; -0.1; Float.nan ]) ])

type details = { source : source option; category : category option; certainty : share option; origin : origin option; topic : topic option }
type item = Good of words * source * category * origin option * bool | Bad

type call =
  | Remember of words * source * category * details * bool
  | Confirm of pick * origin option
  | Defer of pick * origin option
  | Forget of pick * pick option * origin option
  | Correct of pick * words * details
  | Merge of pick list * words option * pick option * details
  | Erase of pick
  | Dismiss of pick * pick
  | Alias of words * words
  | Unalias of words * words
  | Import of item list * bool

(* Written out rather than derived from the type, so that every kind of call comes up and mostly succeeds. *)
let gen_call =
  Gen.(
    let source = oneof_list Kinds.sources and category = oneof_list Kinds.categories in
    let origin = option gen_origin in
    let details =
      map3
        (fun (source, category) certainty (origin, topic) -> { source; category; certainty; origin; topic })
        (pair (option ~ratio:0.4 source) (option ~ratio:0.4 category))
        (option ~ratio:0.4 gen_share)
        (pair origin (option ~ratio:0.4 gen_topic))
    in
    let item =
      oneof_weighted
        [
          (1, return Bad);
          ( 9,
            map3 (fun claim (source, category) (origin, allow) -> Good (claim, source, category, origin, allow))
              gen_words (pair source category) (pair origin bool) );
        ]
    in
    let few one = list_size (int_range 0 4) one in
    oneof_weighted
      [
        ( 6,
          map3 (fun claim (source, category) (d, allow) -> Remember (claim, source, category, d, allow))
            gen_words (pair source category) (pair details bool) );
        (3, map2 (fun id origin -> Confirm (id, origin)) gen_pick origin);
        (2, map2 (fun id origin -> Defer (id, origin)) gen_pick origin);
        (3, map3 (fun id next origin -> Forget (id, next, origin)) gen_pick (option gen_pick) origin);
        (5, map3 (fun id claim d -> Correct (id, claim, d)) gen_pick gen_words details);
        ( 6,
          map3 (fun ids (claim, next) d -> Merge (ids, claim, next, d)) (few gen_pick)
            (pair (option gen_words) (option ~ratio:0.4 gen_pick)) details );
        (1, map (fun id -> Erase id) gen_pick);
        (2, map2 (fun a b -> Dismiss (a, b)) gen_pick gen_pick);
        (1, map2 (fun a b -> Alias (a, b)) gen_words gen_words);
        (1, map2 (fun a b -> Unalias (a, b)) gen_words gen_words);
        (2, map2 (fun items dry_run -> Import (items, dry_run)) (few item) bool);
      ])

(* {1 The model} *)

type row = {
  id : int;
  claim : string;
  certainty : float;
  evidence : int;
  source : source;
  category : category;
  created : float;
  verified : float;
  next : int option;
  reason : string option;
  provenance : string option;
  origins : string list;
  deferred : float option;
  topic : string option;
}

type store = {
  rows : row list;  (** by id *)
  dismissed : ((int * int) * int * float) list;
  aliases : (string * string) list;
}

exception Refused

let refuse_if condition = if condition then raise Refused
let same a b = Text.normalize a = Text.normalize b
let blank text = String.trim text = ""
let union a b = List.fold_left (fun known x -> if List.mem x known then known else known @ [ x ]) [] (a @ b)
let row store id = List.find_opt (fun row -> row.id = id) store.rows
let active store id = match row store id with Some ({ next = None; _ } as row) -> row | _ -> raise Refused
let change store id f = { store with rows = List.map (fun row -> if row.id = id then f row else row) store.rows }
let or_else other = function None -> other | given -> given

let credit provenance row =
  { row with provenance; origins = (match provenance with None -> row.origins | Some p -> union row.origins [ p ]) }

let bounded share =
  refuse_if (not (share >= 0. && share <= 1.));
  Float.min 0.99 (Float.max 0.1 share)

let certainty_of source = function Some share -> bounded share | None -> Kinds.initial_certainty source
let check_topic topic = refuse_if (match topic with Some topic -> blank topic | None -> false)

let insert store ~claim ~certainty ~evidence ~source ~category ~provenance ~topic ~now =
  let id = 1 + List.fold_left (fun last row -> max last row.id) 0 store.rows in
  let row =
    {
      id; claim; certainty; evidence; source; category; created = now; verified = now; next = None;
      reason = None; provenance = None; origins = []; deferred = None; topic;
    }
  in
  ({ store with rows = store.rows @ [ credit provenance row ] }, id)

let supersede store id ~by ~reason ~now =
  change store id (fun row -> { row with next = Some by; reason = Some reason; verified = now })

(** Everything connected by supersession, in either direction. *)
let lineage store id =
  let linked known row =
    match row.next with Some next -> List.mem row.id known || List.mem next known | None -> false
  in
  let rec grow known =
    let more =
      List.concat_map
        (fun row -> if linked known row then [ row.id; Option.get row.next ] else [])
        store.rows
      |> List.append known |> List.sort_uniq compare
    in
    if more = known then known else grow more
  in
  if row store id = None then [] else grow [ id ]

let remember store ~claim ~source ~category ~certainty ~origin ~topic ~allow ~now =
  check_topic topic;
  refuse_if (blank claim);
  let certainty = certainty_of source certainty in
  match List.find_opt (fun row -> row.next = None && same row.claim claim) store.rows with
  | Some known when not allow ->
      let store = change store known.id (fun row -> { row with topic = or_else row.topic topic }) in
      ((if origin = None then store else change store known.id (credit origin)), known.id)
  | _ -> insert store ~claim ~certainty ~evidence:1 ~source ~category ~provenance:origin ~topic ~now

let correct store id claim (d : details) ~now =
  check_topic d.topic;
  let old = active store id in
  let kept given current = given = None || given = Some current in
  if
    same claim old.claim && kept d.source old.source && kept d.category old.category
    && (d.topic = None || d.topic = old.topic)
    && kept d.certainty old.certainty
  then ((if d.origin = None then store else change store id (credit d.origin)), id)
  else
    let source = Option.value d.source ~default:old.source in
    let certainty = certainty_of source d.certainty in
    let store, next =
      insert store ~claim ~certainty ~evidence:1 ~source
        ~category:(Option.value d.category ~default:old.category)
        ~provenance:(or_else old.provenance d.origin)
        ~topic:(or_else old.topic d.topic) ~now
    in
    let store = supersede store id ~by:next ~reason:"corrected" ~now in
    (change store next (fun row -> { row with origins = union row.origins old.origins }), next)

let merge store ids claim successor (d : details) ~now =
  check_topic d.topic;
  let ids = union ids [] in
  refuse_if (ids = [] || (List.length ids = 1 && (successor = None || successor = Some (List.hd ids))));
  let rows = List.map (active store) ids in
  let kept = Option.map (active store) successor in
  let primary = Option.value kept ~default:(List.hd rows) in
  let merged = List.filter (fun row -> Some row.id <> successor) rows in
  let evidence = List.fold_left (fun sum row -> sum + row.evidence) 0 (Option.to_list kept @ merged) in
  let source = Option.value d.source ~default:primary.source in
  let certainty =
    match d.certainty with
    | Some share -> bounded share
    | None ->
        bounded
          (List.fold_left (fun best row -> Float.max best row.certainty)
             (Float.max (Kinds.initial_certainty source) primary.certainty) rows)
  in
  let provenance =
    match d.origin with
    | Some _ as given -> given
    | None -> if List.for_all (fun row -> row.provenance = primary.provenance) rows then primary.provenance else None
  in
  let store, target =
    match kept with
    | Some kept ->
        ( change store kept.id (fun row ->
              credit provenance { row with topic = or_else row.topic d.topic; evidence; certainty }),
          kept.id )
    | None ->
        let claim = Option.value claim ~default:(String.concat " / " (List.map (fun row -> row.claim) rows)) in
        insert store ~claim ~certainty ~evidence ~source
          ~category:(Option.value d.category ~default:primary.category)
          ~provenance ~topic:(or_else primary.topic d.topic) ~now
  in
  let store = List.fold_left (fun store row -> supersede store row.id ~by:target ~reason:"merged" ~now) store merged in
  let origins = List.concat_map (fun row -> row.origins) merged in
  (change store target (fun row -> { row with origins = union row.origins origins }), target)

let alias_words term alias =
  let term = Text.normalize term and alias = Text.normalize alias in
  let single word = word <> "" && not (String.contains word ' ') in
  refuse_if (not (single term && single alias && term <> alias));
  (term, alias)

(** The new store and the belief the call answers with, 0 for none. *)
let model store call ~now =
  match call with
  | Remember (claim, source, category, d, allow) ->
      remember store ~claim ~source ~category ~certainty:d.certainty ~origin:d.origin ~topic:d.topic ~allow ~now
  | Confirm (id, origin) ->
      let old = active store id in
      ( change store id (fun row ->
            credit (or_else old.provenance origin)
              {
                row with
                certainty = Float.min 0.99 (0.3 +. Sys.opaque_identity (0.7 *. row.certainty));
                evidence = row.evidence + 1;
                verified = now;
              }),
        id )
  | Defer (id, origin) ->
      let old = active store id in
      ( change store id (fun row ->
            credit (or_else old.provenance origin) { row with deferred = Some (now +. Sample.day); verified = now }),
        id )
  | Forget (id, successor, origin) ->
      let old = active store id in
      Option.iter (fun next -> ignore (active store next)) successor;
      let store = supersede store id ~by:(Option.value successor ~default:id) ~reason:"forgotten" ~now in
      (change store id (credit (or_else old.provenance origin)), id)
  | Correct (id, claim, d) -> correct store id claim d ~now
  | Merge (ids, claim, successor, d) -> merge store ids claim successor d ~now
  | Erase id ->
      let gone = lineage store id in
      ( {
          store with
          rows = List.filter (fun row -> not (List.mem row.id gone)) store.rows;
          dismissed = List.filter (fun ((a, b), _, _) -> not (List.mem a gone || List.mem b gone)) store.dismissed;
        },
        List.length gone )
  | Dismiss (a, b) ->
      refuse_if (a = b);
      let pair = (min a b, max a b) in
      let count =
        match List.find_opt (fun (known, _, _) -> known = pair) store.dismissed with
        | Some (_, count, _) -> count + 1
        | None -> 1
      in
      let until = now +. (Float.min 90. (7. *. Float.pow 2. (float_of_int (count - 1))) *. Sample.day) in
      let others = List.filter (fun (known, _, _) -> known <> pair) store.dismissed in
      ({ store with dismissed = List.sort compare ((pair, count, until) :: others) }, count)
  | Alias (term, alias) ->
      let pair = alias_words term alias in
      ({ store with aliases = List.sort_uniq compare (pair :: store.aliases) }, 0)
  | Unalias (term, alias) ->
      let pair = alias_words term alias in
      ( { store with aliases = List.filter (( <> ) pair) store.aliases },
        if List.mem pair store.aliases then 1 else 0 )
  | Import (items, dry_run) -> (
      let add store = function
        | Bad -> raise Refused
        | Good (claim, source, category, origin, allow) ->
            fst (remember store ~claim ~source ~category ~certainty:None ~origin ~topic:None ~allow ~now)
      in
      match List.fold_left add store items with
      | next -> if dry_run then (store, 0) else (next, 1)
      | exception Refused -> (store, 0))

(* {1 The engine} *)

let engine db call ~now =
  match call with
  | Remember (claim, source, category, d, allow_duplicate) ->
      (Remember.run db
         { claim; source; category; certainty = d.certainty; provenance = d.origin; topic = d.topic; allow_duplicate }
         ~proximity:true ~now)
        .belief
        .id
  | Confirm (id, provenance) -> (Revise.confirm db id ~provenance ~now).id
  | Defer (id, provenance) -> (Revise.defer db id ~until:(now +. Sample.day) ~provenance ~now).id
  | Forget (id, successor, provenance) -> (Revise.forget db id ~successor ~provenance ~now).id
  | Correct (id, claim, { source; category; certainty; origin = provenance; topic }) ->
      (Revise.correct db id { claim; source; category; certainty; provenance; topic } ~proximity:true ~now).belief.id
  | Merge (ids, claim, successor, { source; category; certainty; origin = provenance; topic }) ->
      (Revise.merge db { ids; claim; successor; source; category; certainty; provenance; topic } ~now).id
  | Erase id -> List.length (Revise.erase db id)
  | Dismiss (a, b) -> (Dismissal.record db a b ~now).count
  | Alias (term, alias) -> Aliases.add db term alias ~now; 0
  | Unalias (term, alias) -> if Aliases.remove db term alias then 1 else 0
  | Import (items, dry_run) ->
      let decode : item -> Remember.input = function
        | Bad -> Fault.raise_ Validation "bad"
        | Good (claim, source, category, provenance, allow_duplicate) ->
            { claim; source; category; certainty = None; provenance; topic = None; allow_duplicate }
      in
      if (Import.run db items ~decode ~dry_run ~now).committed then 1 else 0

let reasons db =
  Db.all db "SELECT superseded_reason FROM beliefs ORDER BY id" [] (fun row -> Db.text_opt row 0)

let stored db ~now =
  let beliefs = Db.all db (Store.select "1 ORDER BY id") [] (Belief.of_row ~now) in
  {
    rows =
      List.map2
        (fun (b : Belief.t) reason ->
          {
            id = b.id; claim = b.claim; certainty = b.certainty; evidence = b.evidence; source = b.source;
            category = b.category; created = b.created_at; verified = b.verified_at; next = b.superseded_by;
            reason; provenance = b.provenance; origins = b.origins; deferred = b.deferred_until; topic = b.topic;
          })
        beliefs (reasons db);
    dismissed =
      Db.all db "SELECT belief_a, belief_b, dismiss_count, resurface_after FROM dismissals ORDER BY 1, 2" []
        (fun row -> ((Db.int row 0, Db.int row 1), Db.int row 2, Db.real row 3));
    aliases = List.map (fun (a : Aliases.t) -> (a.term, a.alias)) (Aliases.list db);
  }

(* {1 What must always hold} *)

let is_sound db =
  Db.exec db "INSERT INTO beliefs_fts(beliefs_fts, rank) VALUES('integrity-check', 1)";
  Db.one db "PRAGMA integrity_check" [] (fun row -> Db.text row 0) = Some "ok"
  && Db.one db "PRAGMA foreign_key_check" [] (fun _ -> ()) = None
  (* Text reads back up to its first NUL, as in every version, so such claims cannot be checked. *)
  && List.for_all Fun.id
       (Db.all db "SELECT claim, claim_normalized, embedding FROM beliefs WHERE instr(claim, char(0)) = 0" [] (fun row ->
            let tokens = Text.tokens (Db.text row 0) in
            Db.text row 1 = String.concat " " tokens
            && Db.vec row 2 = Some (Embedding.of_tokens tokens)))

(** What the views derive, worked out from the model. *)
let views_agree db store ~now =
  let actives = List.filter (fun row -> row.next = None) store.rows in
  let ids = List.map (fun row -> row.id) in
  let status = Review.status db ~by_prefix:true ~now in
  let tally by = List.map (fun (key, count) -> count = List.length (List.filter (fun row -> by row = key) actives)) in
  let kind row =
    match (row.next, row.reason) with
    | Some _, Some "corrected" -> "revised"
    | Some _, Some reason -> reason
    | _ ->
        if row.deferred <> None then "deferred"
        else if row.evidence > 1 && row.verified > row.created then "confirmed"
        else "remembered"
  in
  let log =
    List.sort
      (fun a b -> compare (Float.max b.created b.verified, b.id) (Float.max a.created a.verified, a.id))
      store.rows
  in
  let depth = Review.component_sizes db ~corrections_only:false in
  let rec last seen id =
    match row store id with
    | None -> None
    | Some { next = None; _ } -> Some id
    | Some { next = Some next; _ } -> if List.mem next (id :: seen) then None else last (id :: seen) next
  in
  List.map (fun (b : Belief.t) -> b.id) (Review.list db ~topic:None ~limit:1000. ~now) = ids actives
  && status.active = List.length actives
  && status.total = List.length store.rows
  && List.for_all Fun.id (tally (fun row -> row.source) status.by_source)
  && List.for_all Fun.id (tally (fun row -> row.category) status.by_category)
  && List.fold_left (fun sum (_, count) -> sum + count) 0 (Option.get status.prefixes) = List.length actives
  && List.map (fun (e : Review.entry) -> (e.id, e.kind)) (Review.log db ~limit:1000.)
     = List.map (fun row -> (row.id, kind row)) log
  && List.for_all
       (fun row ->
         let line = lineage store row.id in
         depth row.id = List.length line
         && Store.lineage_ids db row.id = line
         && Store.active_successor db row.id = last [] row.id)
       store.rows
  && List.for_all
       (fun (flagged : Review.flagged) ->
         match row store flagged.belief.id with
         | Some row -> row.next = None && (match row.deferred with Some until -> until <= now | None -> true)
         | None -> false)
       (Review.flags db ~now)

let run calls =
  Sample.with_db (fun db ->
      let step (store, index) call =
        let now = Sample.start +. (float_of_int index *. 0.6 *. Sample.day) in
        let expected = match model store call ~now with next, answer -> (next, Some answer) | exception Refused -> (store, None) in
        let answer = match engine db call ~now with answer -> Some answer | exception error -> if Fault.is_storage error then raise error else None in
        Hunt.Unit.check_eq "the answer" ~expected:(snd expected) ~got:answer;
        Hunt.Unit.check_eq "what is stored" ~expected:(fst expected) ~got:(stored db ~now);
        (fst expected, index + 1)
      in
      let store, index = List.fold_left step ({ rows = []; dismissed = []; aliases = [] }, 0) calls in
      is_sound db && views_agree db store ~now:(Sample.start +. (float_of_int index *. Sample.day)))

(** Beliefs to begin with; a random call would mostly ask for one that is not there. *)
let furnished =
  let plain = { source = None; category = None; certainty = None; origin = None; topic = None } in
  List.mapi
    (fun index claim ->
      let origin = if index mod 2 = 0 then Some ("origin " ^ string_of_int index) else None in
      Remember (claim, Explicit, Fact, { plain with origin }, false))
    [ "one"; "karo: tea"; "three"; "coffee"; "deploys on friday"; "six"; "karo: tea and cake"; "eight" ]

let show_call call =
  let int = string_of_int and text = Printf.sprintf "%S" in
  let option show = function None -> "_" | Some value -> show value in
  let details (d : details) =
    Printf.sprintf "{source %s; category %s; certainty %s; origin %s; topic %s}"
      (option Kinds.source_name d.source) (option Kinds.category_name d.category)
      (option string_of_float d.certainty) (option text d.origin) (option text d.topic)
  in
  let list show items = "[" ^ String.concat "; " (List.map show items) ^ "]" in
  let item = function
    | Bad -> "bad"
    | Good (claim, _, _, origin, allow) -> Printf.sprintf "%S (%s, %b)" claim (option text origin) allow
  in
  match call with
  | Remember (claim, source, category, d, allow) ->
      Printf.sprintf "remember %S %s %s %s allow:%b" claim (Kinds.source_name source)
        (Kinds.category_name category) (details d) allow
  | Confirm (id, origin) -> Printf.sprintf "confirm %d %s" id (option text origin)
  | Defer (id, origin) -> Printf.sprintf "defer %d %s" id (option text origin)
  | Forget (id, next, origin) -> Printf.sprintf "forget %d %s %s" id (option int next) (option text origin)
  | Correct (id, claim, d) -> Printf.sprintf "correct %d %S %s" id claim (details d)
  | Merge (ids, claim, next, d) ->
      Printf.sprintf "merge %s %s into %s %s" (list int ids) (option text claim) (option int next) (details d)
  | Erase id -> Printf.sprintf "erase %d" id
  | Dismiss (a, b) -> Printf.sprintf "dismiss %d %d" a b
  | Alias (a, b) -> Printf.sprintf "alias %S %S" a b
  | Unalias (a, b) -> Printf.sprintf "unalias %S %S" a b
  | Import (items, dry_run) -> Printf.sprintf "import %s dry:%b" (list item items) dry_run

let%prop "any calls leave what the model says [budget 20s: a database and up to 60 writes, 300 times]" =
  Hunt.Prop.forall ~count:300
    ~print:(fun calls -> String.concat "\n" (List.map show_call calls))
    Gen.(list_size (int_range 1 50) gen_call)
    (fun calls -> run (furnished @ calls))
