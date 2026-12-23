(** Something remembered per connection, as long as its content only changes in ways that SQLite's
    own counters show. *)

type 'a entry = {
  value : 'a;
  witness : Db.statement Db.weak;
      (** ends when the connection is closed or its whole content replaced, which the counters may
          miss; held weakly, as a statement keeps its connection alive *)
}

type 'a t

external create : unit -> 'a t = "WeakMap" [@@mel.new]
external entry : 'a t -> Db.t -> 'a entry option = "get" [@@mel.send] [@@mel.return undefined_to_opt]
external keep : 'a t -> Db.t -> 'a entry -> unit = "set" [@@mel.send]

(** Nothing once the witness has ended, or was collected. *)
let find slot db =
  match entry slot db with
  | None -> None
  | Some { value; witness } -> (
      match Db.deref witness with
      | None -> None
      | Some statement -> (
          match Db.get statement [||] with _ -> Some value | exception _ -> None))

let set slot db value = keep slot db { value; witness = Db.weak (Db.prepare db "SELECT 1") }
