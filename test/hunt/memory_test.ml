(* What a connection keeps in memory between searches, against looking at everything anew. *)

open Codex_engine
open Hunt.Prop
open Sample

(* Low enough to match often, high enough to miss often. *)
let thresholds = Gen.oneof_list [ -1.; 0.; 0.1; 0.3; 0.7; 1.; Float.nan ]
let sure similarity ~threshold = not (similarity < threshold)
let vector claim = Embedding.of_tokens (Text.tokens claim)

let same found expected =
  List.equal (fun (a, x) (b, y) -> a = b && (Float.equal x y || x = y)) found expected

(* {1 The index alone} *)

type step = File of string | File_nothing | File_damaged of float | Drop of int

let step =
  Gen.(
    oneof_weighted
      [
        (6, map (fun claim -> File claim) claim);
        (1, pure File_nothing);
        (1, map (fun value -> File_damaged value) (oneof_list [ Float.nan; Float.infinity; 1e30 ]));
        (3, map (fun at -> Drop at) (int_range 0 60));
      ])

let print_step = function
  | File claim -> claim
  | File_nothing -> "(no vector)"
  | File_damaged value -> Printf.sprintf "(damaged %h)" value
  | Drop at -> Printf.sprintf "drop %d" at

let damaged value =
  let vector = Bytes.make (4 * Embedding.dimension) '\000' in
  Bytes.set_int32_le vector 12 (Int32.bits_of_float value);
  Bytes.set_int32_le vector 400 (Int32.bits_of_float 0.5);
  Bytes.to_string vector

let%prop "the index in memory finds what comparing every vector finds" =
  forall
    ~print:Print.(triple (list print_step) string float)
    Gen.(triple (list_size (int_range 0 60) step) claim thresholds)
    (fun (steps, wanted, threshold) ->
      let index = Neighbours.create () and wanted = vector wanted in
      let file kept id vector =
        Neighbours.add index id vector;
        kept @ [ (id, vector) ]
      in
      let kept =
        List.fold_left
          (fun (next, kept) step ->
            match step with
            | File claim -> (next + 2, file kept next (Some (vector claim)))
            | File_nothing -> (next + 2, file kept next None)
            | File_damaged value -> (next + 2, file kept next (Some (damaged value)))
            | Drop at ->
                Neighbours.remove index at;
                (next, List.filter (fun (id, _) -> id <> at) kept))
          (1, []) steps
        |> snd
      in
      let naive =
        List.filter_map
          (fun (id, other) ->
            let similarity = match other with Some other -> Vec.similarity wanted other | None -> 0. in
            if sure similarity ~threshold then Some (id, similarity) else None)
          kept
      in
      same (Neighbours.search index wanted ~threshold) naive)

(* {1 The index behind a connection} *)

type act =
  | Remember of string
  | Correct of int * string
  | Forget of int
  | Erase of int
  | Elsewhere of string  (** another connection writes *)
  | Undone of string  (** in a transaction of the caller that is rolled back *)
  | Damage of int  (** behind the engine's back, on the same connection *)
  | Alias of string
  | Beside  (** the caller writes to a table of its own *)
  | Look

let act =
  Gen.(
    oneof_weighted
      [
        (5, map (fun claim -> Remember claim) claim);
        (2, map2 (fun at claim -> Correct (at, claim)) (int_range 0 30) claim);
        (2, map (fun at -> Forget at) (int_range 0 30));
        (1, map (fun at -> Erase at) (int_range 0 30));
        (1, map (fun claim -> Elsewhere claim) claim);
        (1, map (fun claim -> Undone claim) claim);
        (1, map (fun at -> Damage at) (int_range 0 30));
        (1, map (fun at -> Alias ("w" ^ string_of_int at)) (int_range 0 9));
        (1, pure Beside);
        (3, pure Look);
      ])

let print_act = function
  | Remember claim -> "remember " ^ claim
  | Correct (at, claim) -> Printf.sprintf "correct %d %s" at claim
  | Forget at -> Printf.sprintf "forget %d" at
  | Erase at -> Printf.sprintf "erase %d" at
  | Elsewhere claim -> "elsewhere " ^ claim
  | Undone claim -> "undone " ^ claim
  | Damage at -> Printf.sprintf "damage %d" at
  | Alias word -> "alias " ^ word
  | Beside -> "beside"
  | Look -> "look"

exception Undo

let run db path act =
  let remember db claim =
    ignore
      (Remember.run db
         {
           claim;
           source = Explicit;
           category = Fact;
           certainty = None;
           provenance = None;
           topic = None;
           allow_duplicate = false;
         }
         ~proximity:true ~now:start)
  in
  let some at run =
    match Review.list db ~topic:None ~limit:100. ~now:start with
    | [] -> ()
    | beliefs -> run (List.nth beliefs (at mod List.length beliefs)).id
  in
  match act with
  | Remember claim -> remember db claim
  | Correct (at, claim) ->
      some at (fun id ->
          let input : Revise.correction =
            { claim; source = None; category = None; certainty = None; provenance = None; topic = None }
          in
          ignore (Revise.correct db id input ~proximity:true ~now:start))
  | Forget at ->
      some at (fun id -> ignore (Revise.forget db id ~successor:None ~provenance:None ~now:start))
  | Erase at -> some at (fun id -> ignore (Revise.erase db id))
  | Elsewhere claim -> Opening.write path (fun other -> remember other claim)
  | Undone claim -> (
      try
        Db.transaction db (fun () ->
            remember db claim;
            raise Undo)
      with Undo -> ())
  | Damage at ->
      some at (fun id ->
          Db.run db "UPDATE beliefs SET embedding = x'00' WHERE id = ?" [ Db.of_int id ])
  | Alias word -> Aliases.add db "tea" word ~now:start
  | Beside -> Db.exec db "CREATE TABLE IF NOT EXISTS own (x); INSERT INTO own VALUES (1)"
  | Look -> ()

let stored db =
  Db.all db "SELECT id, embedding FROM beliefs WHERE superseded_by IS NULL ORDER BY id" []
    (fun row -> (Db.int row 0, Db.vec row 1))

let first_duplicate db claim =
  Db.one db
    "SELECT id FROM beliefs WHERE claim_normalized = ? AND superseded_by IS NULL ORDER BY id LIMIT 1"
    [ Db.of_text (Text.normalize claim) ]
    (fun row -> Db.int row 0)

let%prop "searches stay right through every kind of write [budget 4s: a database file each]" =
  forall
    ~print:Print.(pair (list print_act) string)
    Gen.(pair (list_size (int_range 1 25) act) claim)
    (fun (acts, wanted) ->
      let path = Filename.temp_file "codex-memory" ".db" in
      let vector = vector wanted in
      Fun.protect
        ~finally:(fun () ->
          List.iter (fun suffix -> try Sys.remove (path ^ suffix) with Sys_error _ -> ()) [ ""; "-wal"; "-shm" ])
        (fun () ->
          Opening.write path (fun db ->
              List.for_all
                (fun act ->
                  run db path act;
                  let naive =
                    List.filter_map
                      (fun (id, other) ->
                        let similarity =
                          match other with Some other -> Vec.similarity vector other | None -> 0.
                        in
                        if similarity >= 0.3 then Some (id, similarity) else None)
                      (stored db)
                  in
                  let duplicate = first_duplicate db wanted in
                  let probed =
                    Nearby.transaction db (fun write ->
                        fst
                          (Nearby.probe write db ~normalized:(Text.normalize wanted) ~vector
                             ~duplicate:true ~near:true ~threshold:0.3))
                  in
                  same (Nearby.matches db vector ~threshold:0.3) naive && probed = duplicate)
                acts)))

let%test_unit "everything is only read into memory for searches that repeat" =
  let path = Filename.temp_file "codex-memory" ".db" in
  Fun.protect
    ~finally:(fun () ->
      List.iter (fun suffix -> try Sys.remove (path ^ suffix) with Sys_error _ -> ()) [ ""; "-wal"; "-shm" ])
    (fun () ->
      Opening.write path (fun db ->
          let is_known () =
            match Nearby.recollect db with Some (Nearby.Known _), _ -> true | _ -> false
          in
          let expect name expected = Hunt.Unit.check name (is_known () = expected) in
          let act = run db path in
          act (Remember "alpha tea");
          expect "after one search" false;
          act (Remember "beta tea");
          expect "after two" true;
          List.iter
            (fun kept ->
              act kept;
              expect (print_act kept) true)
            [ Alias "chai"; Erase 0; Remember "gamma tea"; Correct (0, "delta tea"); Forget 0; Erase 0 ];
          for round = 1 to 3 do
            List.iter
              (fun other ->
                act other;
                act (Remember (Printf.sprintf "%s %d" (print_act other) round));
                expect (print_act other) false)
              [ Beside; Elsewhere (Printf.sprintf "far %d" round); Undone "never" ]
          done))

(* {1 Shortcuts} *)

let%prop "the best few are those that sorting gives" =
  forall
    ~print:Print.(pair int (list (pair int int)))
    Gen.(pair (int_range (-5) 40) (list_size (int_range 0 60) (pair (int_range 0 9) (int_range 0 99))))
    (fun (limit, items) ->
      let order (a, _) (b, _) = Int.compare a b in
      Slice.best limit order items = Slice.first limit (List.stable_sort order items))

let%prop "a token within lengths is found as in the list of tokens" =
  forall
    ~print:Print.(triple string int int)
    Gen.(triple claim (int_range 1 8) (int_range 1 12))
    (fun (claim, shortest, longest) ->
      let is_even token = Hashtbl.hash token land 1 = 0 in
      Text.has_token claim ~shortest ~longest is_even
      = List.exists
          (fun token ->
            let length = String.length token in
            length >= shortest && length <= longest && is_even token)
          (Text.tokens claim))

let%prop "leaving out superseded beliefs ranks like looking up active ones [budget 2s: a database each]" =
  forall
    ~print:Print.(triple print_claims (list int) string)
    Gen.(triple (claims 1 40) (list_size (int_range 0 30) (int_range 1 40)) claim)
    (fun (claims, forgotten, query) ->
      with_db (fun db ->
          add_all db claims;
          List.iter
            (fun id -> Db.run db "UPDATE beliefs SET superseded_by = id WHERE id = ?" [ Db.of_int id ])
            forgotten;
          match Text.tokens query with
          | [] -> true
          | tokens ->
              let ranks ~few =
                let ranks = Recall.lexical_ranks db tokens query ~few in
                List.map (fun id -> (id, Tbl.find ranks id)) (Tbl.keys ranks)
              in
              let weights ~few =
                let weights = Recall.weigh db tokens ~few in
                (List.map (Recall.weight_of weights) tokens, weights.informative, weights.common_only)
              in
              ranks ~few:true = ranks ~few:false && weights ~few:true = weights ~few:false))
