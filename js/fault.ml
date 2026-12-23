(** Domain errors: the exported JavaScript classes, so [instanceof] works for callers. *)

type code = Conflict | Invariant | Not_found | State | Validation

[%%mel.raw
{|
class CodexError extends Error {
	static name = 'CodexError';
	constructor(code, message) {
		super(message);
		this.code = code;
		this.name = 'CodexError';
	}
}
class CodexConflictError extends CodexError {
	static name = 'CodexConflictError';
	constructor(message) {
		super('conflict', message);
		this.name = 'CodexConflictError';
	}
}
class CodexInvariantError extends CodexError {
	static name = 'CodexInvariantError';
	constructor(message) {
		super('invariant', message);
		this.name = 'CodexInvariantError';
	}
}
class CodexNotFoundError extends CodexError {
	static name = 'CodexNotFoundError';
	constructor(message) {
		super('not_found', message);
		this.name = 'CodexNotFoundError';
	}
}
class CodexStateError extends CodexError {
	static name = 'CodexStateError';
	constructor(message) {
		super('state', message);
		this.name = 'CodexStateError';
	}
}
class CodexValidationError extends CodexError {
	static name = 'CodexValidationError';
	constructor(message) {
		super('validation', message);
		this.name = 'CodexValidationError';
	}
}
|}]

type constructor

let codex_error : constructor = [%mel.raw "CodexError"]
let conflict_error : constructor = [%mel.raw "CodexConflictError"]
let invariant_error : constructor = [%mel.raw "CodexInvariantError"]
let not_found_error : constructor = [%mel.raw "CodexNotFoundError"]
let state_error : constructor = [%mel.raw "CodexStateError"]
let validation_error : constructor = [%mel.raw "CodexValidationError"]

let is_codex_error : 'a. 'a -> bool = [%mel.raw "value => value instanceof CodexError"]
let throw_new : constructor -> string -> 'a = [%mel.raw "(type, message) => { throw new type(message); }"]
let throw : 'a -> 'b = [%mel.raw "error => { throw error; }"]
let generic : constructor = [%mel.raw "Error"]

let raise_ code message =
  throw_new
    (match code with
    | Conflict -> conflict_error
    | Invariant -> invariant_error
    | Not_found -> not_found_error
    | State -> state_error
    | Validation -> validation_error)
    message

let other message = throw_new generic message

(** Raises a caught error again as the very same JavaScript value.

    What no case of a [match] or [try] handles is raised again too, but wrapped in an OCaml
    exception. Where callers of the npm package can see it, the last case has to be this one. *)
let rethrow = function Js.Exn.Error error -> throw error | error -> raise error

external code_of : Js.Exn.t -> string = "code" [@@mel.get]
external display : 'a -> string = "String"

let code = function
  | Js.Exn.Error error when is_codex_error error -> (
      match code_of error with
      | "conflict" -> Some Conflict
      | "not_found" -> Some Not_found
      | "state" -> Some State
      | "validation" -> Some Validation
      | _ -> Some Invariant)
  | _ -> None

(* The low byte is the primary code: 1 a refused statement, 5 busy, 6 locked, 19 a constraint. *)
let storage_of : Js.Exn.t -> int = [%mel.raw "error => error?.errcode & 255"]
let storage = function Js.Exn.Error error -> storage_of error | _ -> 0
let is_busy error = match storage error with 5 | 6 -> true | _ -> false

(** Whether the database itself failed (full, unreadable, locked), not just one statement. *)
let is_storage error = match storage error with 0 | 1 | 19 -> false | _ -> true

let message_of : Js.Exn.t -> string =
  [%mel.raw "error => (error instanceof Error ? error.message : String(error))"]

let message = function Js.Exn.Error error -> message_of error | error -> display error

(** Whether a transaction could not begin because the caller has one open already. *)
let is_nested error = Text.contains (message error) "within a transaction"

(** Always, as nothing can interrupt JavaScript. *)
let is_own _ = true

let describe = function Js.Exn.Error error -> display error | error -> display error
