(** Something remembered per connection, as long as its content only changes in ways that SQLite's
    own counters show. *)

type 'a entry = {
  value : 'a;
  witness : Db.statement Db.weak;
      (** ends when the connection is closed or its whole content replaced, which the counters may
          miss. A statement keeps its connection alive, so it is held weakly, but see {!hold} *)
}

type 'a t

external create : unit -> 'a t = "WeakMap" [@@mel.new]
external entry : 'a t -> Db.t -> 'a entry option = "get" [@@mel.send] [@@mel.return undefined_to_opt]
external keep : 'a t -> Db.t -> 'a entry -> unit = "set" [@@mel.send]

type timer

external after : (unit -> unit) -> int -> timer = "setTimeout"
external unref : timer -> timer = "unref" [@@mel.send]
external refresh : timer -> timer = "refresh" [@@mel.send]

let held = ref []
let timer = ref None

(** Keeps the garbage collector from the witnesses of the connections used last. They are few and let
    go after a minute, so that a connection nobody closes is still collected. *)
let hold (witness : Db.statement) =
  (match !held with
  | latest :: _ when latest == witness -> ()
  | others -> held := witness :: List.filteri (fun at other -> at < 3 && other != witness) others);
  timer :=
    Some
      (match !timer with
      | Some timer -> refresh timer
      | None -> unref (after (fun () -> held := []) 60_000))

(** Nothing once the witness has ended, or was collected. *)
let find slot db =
  match entry slot db with
  | None -> None
  | Some { value; witness } -> (
      match Db.deref witness with
      | None -> None
      | Some statement -> (
          match Db.get statement [||] with
          | _ ->
              hold statement;
              Some value
          | exception _ -> None))

let set slot db value =
  let witness = Db.prepare db "SELECT 1" in
  hold witness;
  keep slot db { value; witness = Db.weak witness }
