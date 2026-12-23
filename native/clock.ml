(** Whole milliseconds since the epoch. *)
external now : unit -> (float[@unboxed]) = "codex_no_bytecode" "codex_now" [@@noalloc]

(** Sleeps for a millisecond. *)
external pause : unit -> unit = "codex_pause"
