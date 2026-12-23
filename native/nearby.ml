(** Similarity search over all active beliefs, streamed straight from the page cache. *)

type write = unit

let removed () (_ : Belief.t) = ()
let added () ~id:_ ~normalized:_ ~vector:_ = ()
let transaction db (body : write -> 'a) = Db.transaction db (fun () -> body ())

(** Steps to the next row of interest: 0 at the end, 1 for a near match, 2 for a duplicate. *)
external next : Db.row -> string -> Vec.t -> bool -> bool -> float -> float array -> int
  = "codex_scan_byte" "codex_scan"

let sql =
  "SELECT id, claim_normalized, embedding FROM beliefs WHERE superseded_by IS NULL ORDER BY id"

let scan db ~normalized ~vector ~duplicate ~near ~threshold =
  Db.with_statement db sql [] (fun row ->
      let similarity = [| 0. |] in
      let rec collect matches =
        match next row normalized vector duplicate near threshold similarity with
        | 0 -> (None, List.rev matches)
        | 1 -> collect ((Db.int row 0, similarity.(0)) :: matches)
        | _ -> (Some (Db.int row 0), [])
      in
      collect [])

(** The first active belief with the same normalized claim, else every match in id order. *)
let probe () db ~normalized ~vector ~duplicate ~near ~threshold =
  if duplicate || near then scan db ~normalized ~vector ~duplicate ~near ~threshold else (None, [])

let matches db vector ~threshold =
  snd (scan db ~normalized:"" ~vector ~duplicate:false ~near:true ~threshold)
