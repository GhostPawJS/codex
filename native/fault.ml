(** Domain errors. *)

type code = Conflict | Invariant | Not_found | State | Validation

exception Codex of code * string
exception Other of string
exception Storage of int * string  (** SQLite: extended result code and message *)

let raise_ code message = raise (Codex (code, message))
let other message = raise (Other message)
let rethrow = raise

let () =
  Callback.register_exception "codex.other" (Other "");
  Callback.register_exception "codex.storage" (Storage (0, ""))

let code = function Codex (code, _) -> Some code | _ -> None

(* The low byte is the primary code: 1 a refused statement, 5 busy, 6 locked, 19 a constraint. *)
let storage = function Storage (code, _) -> code land 255 | _ -> 0
let is_busy error = match storage error with 5 | 6 -> true | _ -> false

(** Whether the database itself failed (full, unreadable, locked), not just one statement. *)
let is_storage error = match storage error with 0 | 1 | 19 -> false | _ -> true

let code_name = function
  | Conflict -> "conflict"
  | Invariant -> "invariant"
  | Not_found -> "not_found"
  | State -> "state"
  | Validation -> "validation"

let class_name = function
  | Conflict -> "CodexConflictError"
  | Invariant -> "CodexInvariantError"
  | Not_found -> "CodexNotFoundError"
  | State -> "CodexStateError"
  | Validation -> "CodexValidationError"

let message = function
  | Codex (_, message) | Other message | Storage (_, message) | Sys_error message -> message
  | Stack_overflow -> "Maximum call stack size exceeded"
  | error -> Printexc.to_string error

(** Whether a transaction could not begin because the caller has one open already. *)
let is_nested error = Text.contains (message error) "within a transaction"

(** Whether the engine or OCaml raised the error. Anything else comes from a signal handler of the
    program around the library, a timeout for instance, and is not the engine's to answer. The
    name alone would not tell: exceptions defined in a function have none of a module. *)
let is_own = function
  | Failure _ | Not_found | Invalid_argument _ | Sys_error _ | End_of_file | Division_by_zero | Match_failure _
  | Assert_failure _ | Stack_overflow | Out_of_memory | Sys_blocked_io | Undefined_recursive_module _ ->
      true
  | error -> String.starts_with ~prefix:"Codex_engine" (Printexc.exn_slot_name error)

(** The error as shown for unexpected failures: class name and message. *)
let describe error =
  (match error with Codex (code, _) -> class_name code | _ -> "Error") ^ ": " ^ message error

let () =
  Printexc.register_printer (function
    | (Codex _ | Other _ | Storage _) as error -> Some (describe error)
    | _ -> None)
