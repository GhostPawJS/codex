(** Something remembered per connection, for as long as it is open. *)

type 'a t = 'a Type.Id.t

let create = Type.Id.make

let find (type a) (slot : a t) (db : Db.t) : a option =
  List.find_map
    (fun (Db.Kept (other, value)) : a option ->
      match Type.Id.provably_equal slot other with Some Equal -> Some value | None -> None)
    db.kept

let set slot (db : Db.t) value =
  let is_other (Db.Kept (other, _)) = Type.Id.uid other <> Type.Id.uid slot in
  db.kept <- Kept (slot, value) :: List.filter is_other db.kept
