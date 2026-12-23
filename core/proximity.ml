(** Nearby active beliefs by embedding similarity. *)

type near = { belief : Belief.t; similarity : float }

let default_limit = 3
let threshold = 0.7

(** Keeps the closest matches that are neither [id] itself nor dismissed, then loads them. *)
let closest db id matches ~limit ~now =
  match List.filter (fun (other, _) -> other <> id) matches with
  | [] -> []
  | matches ->
      let hidden = Tbl.create () in
      List.iter (fun other -> Tbl.set hidden other ()) (Dismissal.hidden_from db id ~now);
      List.filter (fun (other, _) -> not (Tbl.mem hidden other)) matches
      |> List.stable_sort (fun (_, a) (_, b) -> Recall.descending a b)
      |> Slice.first limit
      (* Another process may have erased one since. *)
      |> List.filter_map (fun (other, similarity) ->
             Option.map (fun belief -> { belief; similarity }) (Store.find db other ~now))

let c_embedding = Db.col 0 "embedding"

let list db id ~limit ~threshold ~now =
  let belief = Store.active db id ~now in
  let stored =
    Db.one db "SELECT embedding FROM beliefs WHERE id = ?" [ Db.of_int id ] (fun row ->
        Db.vec row c_embedding)
  in
  let origin =
    match Option.join stored with
    | Some vector -> vector
    | None -> Embedding.of_tokens (Text.tokens belief.claim)
  in
  closest db id (Nearby.matches db origin ~threshold) ~limit ~now

let near db id ~now = list db id ~limit:default_limit ~threshold ~now
