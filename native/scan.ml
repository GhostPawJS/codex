(** Similarity search in one pass over the stored beliefs, straight from the page cache. *)

(** Steps to the next match and tells whether there is one. *)
external next : Db.row -> Vec.t -> float -> float array -> bool = "codex_scan"

let sql = "SELECT id, embedding FROM beliefs WHERE superseded_by IS NULL ORDER BY id"

(** Every match in id order, with its similarity. *)
let run db vector ~threshold =
  Db.with_statement db sql [] (fun row ->
      let similarity = [| 0. |] in
      let rec collect matches =
        if next row vector threshold similarity then
          collect ((Db.int row 0, similarity.(0)) :: matches)
        else List.rev matches
      in
      collect [])
