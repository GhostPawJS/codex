(* Similarity, duplicates and recall against versions that look at everything. *)

open Codex_engine
open Hunt.Prop
open Sample

let vector claim = Embedding.of_tokens (Text.tokens claim)

let cosine a b =
  let dot = ref 0. and na = ref 0. and nb = ref 0. in
  for i = 0 to Vec.length a - 1 do
    let x = Vec.get a i and y = Vec.get b i in
    dot := !dot +. (x *. y);
    na := !na +. (x *. x);
    nb := !nb +. (y *. y)
  done;
  if !na = 0. || !nb = 0. then 0. else !dot /. sqrt (!na *. !nb)

let active db =
  Db.all db "SELECT id, claim FROM beliefs WHERE superseded_by IS NULL ORDER BY id" [] (fun row ->
      (Db.int row 0, Db.text row 1))

(* {1 Similarity} *)

let%prop "similarity is the cosine" =
  forall ~print:Print.(pair string string) Gen.(pair claim claim) (fun (a, b) ->
      let a = vector a and b = vector b in
      Float.abs (Vec.similarity a b -. cosine a b) < 1e-12 && Vec.similarity a b = Vec.similarity b a)

let%prop "the scan finds what looking at everything finds [budget 2s: a database each]" =
  forall ~print:Print.(triple print_claims string float)
    Gen.(triple (claims 0 40) claim (float_range 0.05 0.95))
    (fun (claims, wanted, threshold) ->
      with_db (fun db ->
          add_all db claims;
          let wanted = vector wanted in
          let naive =
            List.filter_map
              (fun (id, claim) ->
                let similarity = Vec.similarity wanted (vector claim) in
                if similarity >= threshold then Some (id, similarity) else None)
              (active db)
          in
          Nearby.matches db wanted ~threshold = naive))

(* {1 Pairs} *)

let brute vectors floor =
  let found = ref [] in
  Array.iteri
    (fun later b ->
      for earlier = 0 to later - 1 do
        if Vec.similarity vectors.(earlier) b >= floor then found := (earlier, later) :: !found
      done)
    vectors;
  List.sort compare !found

(** Vectors of any length and content, zeros and other lengths included. *)
let odd_vector =
  let value = Gen.oneof_list [ 0.; 0.; 0.; 1.; -1.; 0.5; 1e-3; 3e10; 1e-20 ] in
  Gen.(map (fun values -> Vec.unit_of (Array.of_list values)) (list_size (oneof_list [ 0; 1; 7; 16; 256 ]) value))

let some_vectors =
  Gen.(
    oneof
      [
        map (fun claims -> Array.of_list (List.map vector claims)) (claims 0 120);
        array_size (int_range 0 60) odd_vector;
      ])

let%prop "no similar pair is missed [budget 3s: all pairs of 100 lists]" =
  forall ~print:Print.(pair (fun v -> string_of_int (Array.length v)) float)
    Gen.(pair some_vectors (float_range 0.1 0.99))
    (fun (vectors, floor) ->
      let found = ref [] in
      Pairs.near vectors ~floor:(fun () -> floor) (fun a b ->
          if Vec.similarity vectors.(a) vectors.(b) >= floor then found := (a, b) :: !found);
      List.sort compare !found = brute vectors floor)

let%test "pairs across blocks are found once each [budget 5s: 700,000 pairs]" =
  let vectors = Array.init 1200 (fun i -> vector (Printf.sprintf "claim number %d about topic %d" i (i mod 90))) in
  let found = ref [] in
  Pairs.near vectors ~floor:(fun () -> 0.8) (fun a b ->
      if Vec.similarity vectors.(a) vectors.(b) >= 0.8 then found := (a, b) :: !found);
  List.sort compare !found = brute vectors 0.8 && List.length !found > 300

let naive_duplicates db ~cross_entity ~limit ~now =
  let entity claim =
    if cross_entity then ""
    else match String.index_opt claim ':' with Some at -> Text.normalize (String.sub claim 0 at) | None -> ""
  in
  let hidden =
    Db.all db "SELECT belief_a, belief_b FROM dismissals WHERE resurface_after > ?" [ Db.of_real now ]
      (fun row -> (Db.int row 0, Db.int row 1))
  in
  let all = active db in
  List.concat_map
    (fun (a, x) ->
      List.filter_map
        (fun (b, y) ->
          let similarity = Vec.similarity (vector x) (vector y) in
          if a < b && entity x = entity y && similarity >= 0.7 && not (List.mem (a, b) hidden) then
            Some { Review.a; b; claim_a = x; claim_b = y; similarity }
          else None)
        all)
    all
  |> List.sort (fun (x : Review.pair) (y : Review.pair) ->
         compare (-.x.similarity, x.a, x.b) (-.y.similarity, y.a, y.b))
  |> List.filteri (fun index _ -> index < limit)

let print_pairs = Print.(list (fun (p : Review.pair) -> Printf.sprintf "%d-%d %h" p.a p.b p.similarity))

let%prop "duplicates are the closest pairs of an entity [budget 5s: all pairs, a database each]" =
  agree ~print:Print.(quad print_claims bool int (list (pair int int))) ~show:print_pairs
    Gen.(quad (claims 0 70) bool (oneof_list [ 0; 1; 3; 20; 10_000; max_int ])
        (list_size (int_range 0 6) (pair (int_range 1 20) (int_range 21 40))))
    (fun (claims, cross_entity, limit, dismissed) ->
      with_db (fun db ->
          add_all db claims;
          List.iter (fun (a, b) -> ignore (Dismissal.record db a b ~now:start)) dismissed;
          naive_duplicates db ~cross_entity ~limit ~now:start))
    (fun (claims, cross_entity, limit, dismissed) ->
      with_db (fun db ->
          add_all db claims;
          List.iter (fun (a, b) -> ignore (Dismissal.record db a b ~now:start)) dismissed;
          Review.duplicates db ~cross_entity ~limit ~now:start))

let%test "every limit cuts the same list [budget 1s: 60 similar claims]" =
  with_db (fun db ->
      add_all db (List.init 60 (fun i -> Printf.sprintf "karo: the weekly report number %d is late" i));
      let all = naive_duplicates db ~cross_entity:false ~limit:max_int ~now:start in
      let agrees limit =
        Review.duplicates db ~cross_entity:false ~limit ~now:start = Slice.first limit all
      in
      List.length all > 1000
      && List.for_all agrees [ 0; 1; 2; 20; 500; 999_999; 1_000_000; max_int / 2; max_int; -1; -1000 ])

(* {1 Entities} *)

(** Every active claim whose entity opens the query, by reading them all. *)
let%prop "entities are found as if every claim was read [budget 3s: a database each]" =
  forall ~count:300 ~print:Print.(pair print_claims string) Gen.(pair (claims 0 25) (oneof [ entity; claim ]))
    (fun (claims, query) ->
      with_db (fun db ->
          add_all db claims;
          let tokens = Text.tokens query in
          let naive = List.filter_map (fun (id, claim) -> if Recall.leads tokens claim then Some id else None) (active db) in
          List.sort_uniq compare (Recall.entity_matches db tokens) = (if tokens = [] then [] else naive)))

(* {1 Recall} *)

type filter = { topic : int option; category : bool; source : bool; prefix : bool; fts : bool }

let options filter : Recall.options =
  {
    Recall.defaults with
    topic = Option.map (fun n -> Some ("topic " ^ string_of_int (n land 1))) filter.topic;
    category = (if filter.category then Some Kinds.Fact else None);
    source = (if filter.source then Some Kinds.Observed else None);
    prefix = (if filter.prefix then Some "KARO" else None);
    limit = 1000;
    min_score = 0.;
  }

let fill db claims =
  List.iteri
    (fun index claim ->
      ignore
        (remember db claim
           ?topic:(if index mod 3 = 0 then None else Some ("topic " ^ string_of_int (index land 1)))
           ~source:(if index mod 2 = 0 then Kinds.Observed else Kinds.Explicit)
           ~category:(if index mod 5 < 3 then Kinds.Fact else Kinds.Custom)))
    claims;
  if List.length claims > 4 then (
    ignore (Revise.forget db 2 ~successor:None ~provenance:None ~now:start);
    ignore (Revise.forget db 4 ~successor:(Some 1) ~provenance:None ~now:start))

let ids (found : Recall.outcome) = List.map (fun (hit : Recall.hit) -> hit.belief.id) found.hits

let%prop "recall keeps its promises [budget 5s: a database each]" =
  forall ~count:300 ~print:Print.(triple print_claims string (fun _ -> "filter"))
    Gen.(
      triple (claims 0 40)
        (oneof [ claim; word; entity; words 8 20 ])
        (map (fun ((topic, category), (source, prefix)) -> { topic; category; source; prefix; fts = false })
           (pair (pair (option nat) bool) (pair bool bool))))
    (fun (claims, query, filter) ->
      with_db (fun db ->
          fill db claims;
          let options = options filter in
          let found = Recall.search db query options ~now:start in
          let accepted (hit : Recall.hit) =
            let belief = hit.belief in
            Belief.is_active belief
            && (options.topic = None || options.topic = Some belief.topic)
            && ((not filter.category) || belief.category = Fact)
            && ((not filter.source) || belief.source = Observed)
            && ((not filter.prefix)
               || String.starts_with ~prefix:"karo" (Unicode.lowercase (Text.trim_start belief.claim)))
            && hit.similarity <= 1.000001
            && hit.score > 0.
          in
          let known = ids found in
          let few = Recall.search db query { options with limit = 2 } ~now:start in
          List.for_all accepted found.hits
          && List.length (List.sort_uniq compare known) = List.length known
          && ids few = List.filteri (fun index _ -> index < 2) known
          && ids (Recall.search db query options ~now:start) = known))

let%prop "a claim finds itself [budget 3s: a database each]" =
  forall ~print:Print.(pair print_claims int) Gen.(pair (claims 1 18) nat) (fun (claims, pick) ->
      with_db (fun db ->
          add_all db claims;
          let pick = pick mod List.length claims in
          let claim = List.nth claims pick in
          assume (Text.tokens claim <> []);
          let found = Recall.search db claim { Recall.defaults with limit = 1000; min_score = 0. } ~now:start in
          List.exists (fun (hit : Recall.hit) -> hit.belief.normalized = Text.normalize claim) found.hits))

let%prop "no query breaks the search [budget 3s: 1,000 queries]" =
  let db = fresh () in
  add_all db [ "karo: prefers coffee"; "Deploys go out on tuesdays"; "NEAR AND OR NOT"; "\"quoted\"" ];
  forall ~count:1000 ~print:Print.string
    Gen.(
      oneof
        [
          string;
          map (String.concat " ")
            (list_size (int_range 0 8)
               (oneof_list [ "\""; "NEAR("; ")"; "AND"; "OR"; "NOT"; "*"; "^"; ":"; "claim:"; "-"; "+"; "karo"; "{"; "'"; "\000" ]));
        ])
    (fun query ->
      (* SQLite reads a phrase up to its first NUL, where the closing quote is missing. *)
      (match Recall.search db query Recall.defaults ~now:start with
      | plain -> List.length plain.hits <= 20
      | exception error -> String.contains query '\000' && Fault.code error = Some Validation)
      &&
      match Recall.search db query { Recall.defaults with raw_fts = true } ~now:start with
      | _ -> true
      | exception error -> Fault.code error = Some Validation)

let%test "a damaged index is an error, not an empty answer" =
  with_db (fun db ->
      ignore (add db "karo: prefers coffee");
      Db.exec db "DELETE FROM beliefs_fts_data WHERE id > 10";
      match Recall.search db "coffee" Recall.defaults ~now:start with
      | _ -> false
      | exception error -> Fault.is_storage error)
