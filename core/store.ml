(** Row-level access to beliefs: lookups, insertion and lineage traversal. *)

let select where = "SELECT " ^ Belief.columns ^ " FROM beliefs WHERE " ^ where
let sql_by_id = select "id = ?"
let sql_active = select "id = ? AND superseded_by IS NULL"
let find db id ~now = Db.one db sql_by_id [ Db.of_int id ] (Belief.of_row ~now)

let reload db id ~now ~action =
  match find db id ~now with
  | Some belief -> belief
  | None -> Fault.other (action ^ " belief could not be reloaded.")

let sql_same_claim =
  "SELECT id FROM beliefs WHERE claim_normalized = ? AND superseded_by IS NULL ORDER BY id LIMIT 1"

let c_id = Db.col 0 "id"

(** The first active belief with this normalized claim. *)
let same_claim db normalized =
  Db.one db sql_same_claim [ Db.of_text normalized ] (fun row -> Db.int row c_id)

(* True for every value but NULL. Unlike IS NOT NULL, a range makes SQLite use the index on this
   column, where it finds a few superseded beliefs without reading the others. *)
let is_rarely_superseded = "superseded_by >= -9223372036854775808"
let c_few = Db.col 0 "few"

(** Whether under a quarter of the beliefs is superseded, which an index tells. *)
let has_few_superseded db =
  Option.value ~default:false
    (Db.one db
       "SELECT 4 * (SELECT COUNT(*) FROM beliefs WHERE superseded_by IS NOT NULL) < (SELECT \
        COUNT(*) FROM beliefs) AS few"
       []
       (fun row -> Db.int row c_few = 1))

(** The condition for superseded beliefs that is quicker here: many are found faster by reading
    everything in order. *)
let is_superseded db =
  if has_few_superseded db then is_rarely_superseded else "superseded_by IS NOT NULL"

let c_successor = Db.col 0 "superseded_by"

(** Follows supersession to the active end; [None] on missing rows and cycles. *)
let active_successor db id =
  let seen = Tbl.create () in
  let rec follow id =
    if Tbl.mem seen id then None
    else (
      Tbl.set seen id ();
      match
        Db.one db "SELECT superseded_by FROM beliefs WHERE id = ?" [ Db.of_int id ] (fun row ->
            Db.int_opt row c_successor)
      with
      | None -> None
      | Some None -> Some id
      | Some (Some next) -> follow next)
  in
  follow id

let active db id ~now =
  match Db.one db sql_active [ Db.of_int id ] (Belief.of_row ~now) with
  | Some belief -> belief
  | None -> (
      let id' = Num.show id in
      match active_successor db id with
      | Some next ->
          let next = Num.show next in
          Fault.raise_ Not_found
            ("Belief " ^ id' ^ " was superseded by " ^ next ^ "; use " ^ next ^ ".")
      | None -> Fault.raise_ Not_found ("Active belief " ^ id' ^ " was not found."))

(** Everything needed to insert a claim, computed before the write lock is taken. *)
type prepared = { claim : string; normalized : string; vector : Vec.t }

let prepare claim =
  let tokens = Text.tokens claim in
  { claim; normalized = Text.concat " " tokens; vector = Embedding.of_tokens tokens }

let insert db prepared ~source ~category ~certainty ~evidence ~provenance ~topic ~now =
  Db.insert db
    "INSERT INTO beliefs (claim, claim_normalized, certainty, evidence, source, category, \
     created_at, verified_at, superseded_by, provenance, deferred_until, embedding, embedding_norm, \
     embedding_dim, embedding_version, topic) VALUES (?, ?, ?, ?, ?, ?, ?, ?, NULL, ?, NULL, ?, 1, \
     ?, ?, ?)"
    [
      Db.of_text prepared.claim;
      Db.of_text prepared.normalized;
      Db.of_real certainty;
      Db.of_int evidence;
      Db.of_text (Kinds.source_name source);
      Db.of_text (Kinds.category_name category);
      Db.of_real now;
      Db.of_real now;
      Db.of_text_opt provenance;
      Db.of_vec prepared.vector;
      Db.of_int Embedding.dimension;
      Db.of_text Embedding.version;
      Db.of_text_opt topic;
    ]

(* Walks predecessors and successors through indexes. SQLite before 3.34, which callers may bring,
   accepts only one recursive arm. *)
let lineage =
  "WITH RECURSIVE lineage(id) AS (SELECT id FROM beliefs WHERE id = ? UNION SELECT b.id FROM \
   lineage l CROSS JOIN beliefs b ON b.id IN (SELECT id FROM beliefs WHERE superseded_by = l.id \
   UNION ALL SELECT superseded_by FROM beliefs WHERE id = l.id)) "

let sql_lineage_ids = lineage ^ "SELECT id FROM lineage ORDER BY id"

let sql_lineage =
  lineage ^ select "id IN (SELECT id FROM lineage) ORDER BY created_at ASC, id ASC"

let c_id = Db.col 0 "id"
let lineage_ids db id = Db.all db sql_lineage_ids [ Db.of_int id ] (fun row -> Db.int row c_id)
let lineage db id ~now = Db.all db sql_lineage [ Db.of_int id ] (Belief.of_row ~now)
let c_origins = Db.col 0 "provenance_sources"

let origins db id =
  match
    Db.one db "SELECT provenance_sources FROM beliefs WHERE id = ?" [ Db.of_int id ] (fun row ->
        Db.text_opt row c_origins)
  with
  | None | Some None -> []
  | Some stored -> Belief.parse_origins ~provenance:None stored

(** Carries every predecessor reference forward without dropping the target's own. *)
let inherit_origins db target predecessors =
  let merged = Tbl.create () in
  List.iter
    (fun id -> List.iter (fun origin -> Tbl.set merged origin ()) (origins db id))
    (target :: predecessors);
  Db.run db "UPDATE beliefs SET provenance_sources = ? WHERE id = ?"
    [ Db.of_text (Json.print (Json.list Json.text (Tbl.keys merged))); Db.of_int target ]
