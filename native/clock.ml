(** Whole milliseconds since the epoch. *)
external now : unit -> (float[@unboxed]) = "codex_now_byte" "codex_now" [@@noalloc]

(** Sleeps for a millisecond. *)
external pause : unit -> unit = "codex_pause"
