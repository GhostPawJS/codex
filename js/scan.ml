(** Reading the vectors of all active beliefs. *)

let c_id = Db.col 0 "id"
let c_embedding = Db.col 1 "embedding"

(** Every match in id order, with its similarity, without keeping anything. *)
let run db vector ~threshold =
  let matches = ref [] in
  Db.iter db "SELECT id, embedding FROM beliefs WHERE superseded_by IS NULL ORDER BY id" []
    (fun row ->
      let similarity =
        match Db.vec row c_embedding with
        | Some other -> Vec.similarity vector other
        | None -> 0.
      in
      if Neighbours.is_similar similarity ~threshold then matches := (Db.int row c_id, similarity) :: !matches);
  List.rev !matches

(** Whether a first search shall use {!run}. Here, keeping what is read adds little to reading it. *)
let is_quick = false

(* One object for each vector would take longer than all the rest. SQLite joins the vectors of many
   beliefs instead: as text, which leaves the bytes of a UTF-8 database alone. *)

let part = 1024

let sql_part =
  "SELECT id, embedding FROM beliefs WHERE superseded_by IS NULL AND id > ? ORDER BY id LIMIT "
  ^ string_of_int part

let sql_joined =
  "SELECT count(*) AS count, json_group_array(id) AS ids, CAST(group_concat(embedding, '') AS \
   BLOB) AS vectors, total(typeof(embedding) = 'blob' AND length(embedding) = "
  ^ string_of_int (4 * Embedding.dimension)
  ^ ") AS regular, (SELECT encoding FROM pragma_encoding) AS encoding FROM (" ^ sql_part ^ ")"

let c_count = Db.col 0 "count"
let c_ids = Db.col 1 "ids"
let c_vectors = Db.col 2 "vectors"
let c_regular = Db.col 3 "regular"
let c_encoding = Db.col 4 "encoding"

external ids_of : string -> int array = "parse" [@@mel.scope "JSON"]

(* Reading a row with any other id raises an error, which JSON does not. *)
external is_exact : int -> bool = "isSafeInteger" [@@mel.scope "Number"]

type joined = { ids : int array; vectors : Vec.t option }

let joined row =
  let count = Db.int row c_count in
  let ids = if count = 0 then [||] else ids_of (Db.text row c_ids) in
  let is_plain =
    Db.int row c_regular = count
    && Db.text row c_encoding = "UTF-8"
    && Array.for_all is_exact ids
  in
  match if is_plain then Db.vec row c_vectors else None with
  | Some all when Vec.length all = count * Embedding.dimension -> { ids; vectors = Some all }
  | _ -> { ids; vectors = None }

(* Vectors of another length resemble nothing. *)
let regular = function
  | Some vector when Vec.length vector = Embedding.dimension -> Some vector
  | _ -> None

let rec visit_after db last visit =
  let after = [ Db.of_real last ] in
  match Db.one db sql_joined after joined with
  | None | Some { ids = [||]; _ } -> ()
  | Some { ids; vectors } ->
      (match vectors with
      | Some all ->
          Array.iteri (fun index id -> visit id (Some all) ~at:(index * Embedding.dimension)) ids
      | None ->
          Db.iter db sql_part after (fun row ->
              visit (Db.int row c_id) (regular (Db.vec row c_embedding)) ~at:0));
      let count = Array.length ids in
      if count = part then visit_after db (float_of_int ids.(count - 1)) visit

(** Visits every active belief in id order, with its vector, which starts [~at] a place. *)
let each db visit = Db.reading db (fun () -> visit_after db Float.neg_infinity visit)
