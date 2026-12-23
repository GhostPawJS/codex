(** Directed single-word query aliases. *)

type t = { term : string; alias : string; created_at : float }

let words term alias =
  let term = Text.normalize term and alias = Text.normalize alias in
  let single word = word <> "" && not (Text.contains word " ") in
  if single term && single alias && term <> alias then (term, alias)
  else
    Fault.raise_ Validation "Query aliases require two distinct, non-empty single words."

let add db term alias ~now =
  let term, alias = words term alias in
  Nearby.unrelated db (fun () ->
      Db.run db "INSERT OR IGNORE INTO query_aliases (term, alias, created_at) VALUES (?, ?, ?)"
        [ Db.of_text term; Db.of_text alias; Db.of_real now ])

let remove db term alias =
  let term, alias = words term alias in
  Nearby.unrelated db (fun () ->
      Db.change db "DELETE FROM query_aliases WHERE term = ? AND alias = ?"
        [ Db.of_text term; Db.of_text alias ]
      > 0)

let c_term = Db.col 0 "term"
let c_alias = Db.col 1 "alias"
let c_created = Db.col 2 "created_at"

let list db =
  Db.all db "SELECT term, alias, created_at FROM query_aliases ORDER BY term, alias" [] (fun row ->
      {
        term = Db.text row c_term;
        alias = Db.text row c_alias;
        created_at = Db.real row c_created;
      })

let c_only = Db.col 0 "alias"

(** Query tokens followed by every alias they introduce. *)
let expand db tokens =
  let seen = Tbl.create () and extra = ref [] in
  List.iter (fun token -> Tbl.set seen token ()) tokens;
  List.iter
    (fun token ->
      Db.iter db "SELECT alias FROM query_aliases WHERE term = ? ORDER BY alias"
        [ Db.of_text token ]
        (fun row ->
          let alias = Db.text row c_only in
          if not (Tbl.mem seen alias) then (
            Tbl.set seen alias ();
            extra := alias :: !extra)))
    tokens;
  match !extra with [] -> tokens | extra -> tokens @ List.rev extra
