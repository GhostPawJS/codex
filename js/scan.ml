(** Similarity search in one pass over the stored beliefs. *)

let sql = "SELECT id, embedding FROM beliefs WHERE superseded_by IS NULL ORDER BY id"
let c_id = Db.col 0 "id"
let c_embedding = Db.col 1 "embedding"

(** Every match in id order, with its similarity. *)
let run db vector ~threshold =
  let matches = ref [] in
  Db.iter db sql [] (fun row ->
      let similarity =
        match Db.vec row c_embedding with
        | Some other -> Vec.similarity vector other
        | None -> 0.
      in
      if not (similarity < threshold) then matches := (Db.int row c_id, similarity) :: !matches);
  List.rev !matches
