(** What the suites share: a database in memory and generators for beliefs that resemble each other. *)

open Codex_engine
module Gen = Hunt.Prop.Gen
module Print = Hunt.Prop.Print

let day = Belief.day_ms
let start = 1_750_000_000_000.

let fresh () =
  let db = Db.open_write Opening.memory in
  Schema.install db;
  db

let with_db run =
  let db = fresh () in
  Fun.protect ~finally:(fun () -> Db.close db) (fun () -> run db)

let count db sql = Option.get (Db.one db ("SELECT " ^ sql ^ " AS n") [] (fun row -> Db.int row 0))

(* Few words, so that claims collide; some differ by one letter, some are not ASCII. *)
let vocabulary =
  [|
    "deploy"; "deploys"; "deployed"; "tuesday"; "tuesdays"; "friday"; "coffee"; "prefers"; "the";
    "karo"; "Karo"; "team"; "teams"; "Müller"; "café"; "日本"; "naïve"; "a"; "x1"; "42"; "🙂";
    "release"; "releases"; "relaese"; "O'Neil"; "e-mail"; "ZÜRICH"; "İstanbul";
  |]

let word = Gen.oneof_array vocabulary
let entity = Gen.oneof_list [ "karo"; "Karo"; "karo mi"; "Müller"; "deploy"; "x1"; "日本"; " team "; "" ]
let words low high = Gen.(map (String.concat " ") (list_size (int_range low high) word))

let claim =
  Gen.(
    oneof_weighted
      [
        (3, map2 (fun entity rest -> entity ^ ": " ^ rest) entity (words 1 6));
        (3, words 1 7);
        (1, map2 (fun a b -> a ^ ", " ^ b ^ ".") (words 1 3) (words 1 3));
      ])

let remember ?(now = start) ?topic ?(source = Kinds.Explicit) ?(category = Kinds.Fact) ?provenance
    ?certainty ?(allow_duplicate = true) db claim =
  Remember.run db
    { claim; source; category; certainty; provenance; topic; allow_duplicate }
    ~proximity:false ~now

let add db claim = (remember db claim).belief.id
let add_all db claims = Db.transaction db (fun () -> List.iter (fun c -> ignore (add db c)) claims)
let claims low high = Gen.(list_size (int_range low high) claim)
let print_claims = Print.(list string)

let collate a b = Text.compare_keys (Text.sort_key a) (Text.sort_key b)
