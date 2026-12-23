(** Reading the vectors of all active beliefs, straight from the page cache. *)

(** Steps to the next match and tells whether there is one. *)
external next : Db.row -> Vec.t -> float -> float array -> bool = "codex_scan"

let sql = "SELECT id, embedding FROM beliefs WHERE superseded_by IS NULL ORDER BY id"

(** Every match in id order, with its similarity, without keeping anything. *)
let run db vector ~threshold =
  Db.with_statement db sql [] (fun row ->
      let similarity = [| 0. |] in
      let rec collect matches =
        if next row vector threshold similarity then
          collect ((Db.int row 0, similarity.(0)) :: matches)
        else List.rev matches
      in
      collect [])

(** Whether a first search shall use {!run}: it takes a fraction of what keeping every vector does. *)
let is_quick = true

(* Vectors of another length resemble nothing. *)
let regular = function
  | Some vector when Vec.length vector = Embedding.dimension -> Some vector
  | _ -> None

(** Visits every active belief in id order, with its vector, which starts [~at] a place. *)
let each db visit = Db.iter db sql [] (fun row -> visit (Db.int row 0) (regular (Db.vec row 1)) ~at:0)
