(** The process environment of the command line and the MCP server. *)

type build = { variant : string; target : string option }

external fill_streams : unit -> unit = "codex_fill_streams" [@@noalloc]
external isatty : int -> bool = "codex_isatty" [@@noalloc]
external real_path : string -> string = "codex_realpath"
external user_home : unit -> string = "codex_user_home"

(** Inode and change time; empty when the file is gone. *)
external fingerprint : string -> string = "codex_fingerprint"

external kind : string -> int = "codex_file_kind" [@@noalloc]
external mkdir : string -> string = "codex_mkdir"
external create_private : string -> unit = "codex_create_private"

(** Writes everything, waiting for a slow reader; answers the system's complaint or "". *)
external write : int -> string -> string = "codex_write"

(** Waits for input and fills the start of the buffer; 0 at the end. *)
external read : int -> bytes -> int = "codex_read"

(* The stubs raise errors that this module registers. *)
let _ : exn -> string = Fault.message

let build = { variant = "binary"; target = Some Target.name }
let env name = Option.map Unicode.of_bytes (Sys.getenv_opt name)
let argv () = List.map Unicode.of_bytes (List.tl (Array.to_list Sys.argv))
let exists path = kind path > 0
let is_file path = kind path = 1

(* {1 Streams} *)

let pending = Buffer.create 4096
let complaint = ref ""

(** Sends what was printed. Failures are kept for {!finish}: there is nobody to tell before. *)
let flush () =
  let text = Buffer.contents pending in
  Buffer.clear pending;
  if text <> "" && !complaint = "" then complaint := write 1 text

let out text = Buffer.add_string pending (Unicode.well_formed text)

let err text =
  flush ();
  ignore (write 2 (Unicode.well_formed text))

(** Whether output can no longer be written. *)
let is_mute () = !complaint <> ""

(** The exit code: that of the command, unless its output got lost. *)
let finish code =
  flush ();
  if not (is_mute ()) then code
  else (
    (* A reader such as [head] leaves when it has enough. *)
    if !complaint <> "Broken pipe" then err ("Cannot write output: " ^ !complaint ^ "\n");
    if code = 0 then 1 else code)

let stdin_is_tty () = isatty 0

let chunk = Bytes.create 65536
let start = ref 0
let stop = ref 0

(** Appends input to [into] up to a line break, or all of it; [false] at the end of input. *)
let rec collect into ~line =
  if !start = !stop then (
    start := 0;
    stop := read 0 chunk);
  if !stop = 0 then false
  else
    match if line then Bytes.index_from_opt chunk !start '\n' else None with
    | Some at when at < !stop ->
        Buffer.add_subbytes into chunk !start (at - !start);
        start := at + 1;
        true
    | _ ->
        Buffer.add_subbytes into chunk !start (!stop - !start);
        start := !stop;
        collect into ~line

let read_stdin () =
  let text = Buffer.create 4096 in
  ignore (collect text ~line:false);
  Unicode.of_bytes (Buffer.contents text)

(** The next line of standard input without its line break. *)
let read_line () =
  let line = Buffer.create 256 in
  if collect line ~line:true || Buffer.length line > 0 then
    Some (Unicode.of_bytes (Buffer.contents line))
  else None

let read_file path =
  if kind path = 2 then None
  else match In_channel.with_open_bin path In_channel.input_all with text -> Some (Unicode.of_bytes text) | exception _ -> None

(* {1 Paths} *)

let normalize path =
  let absolute = String.starts_with ~prefix:"/" path in
  let add parts = function
    | "" | "." -> parts
    | ".." -> (
        match parts with
        | [] when absolute -> []
        | [] | ".." :: _ -> ".." :: parts
        | _ :: rest -> rest)
    | part -> part :: parts
  in
  let joined = String.concat "/" (List.rev (List.fold_left add [] (String.split_on_char '/' path))) in
  if absolute then "/" ^ joined else if joined = "" then "." else joined

let home () = match env "HOME" with Some home -> home | None -> user_home ()
let join base path = normalize (if base = "" then path else base ^ "/" ^ path)

let absolute path =
  normalize (if String.starts_with ~prefix:"/" path then path else Sys.getcwd () ^ "/" ^ path)

let dirname path =
  let rec trim at = if at > 1 && path.[at - 1] = '/' then trim (at - 1) else at in
  let size = trim (String.length path) in
  match String.rindex_from_opt path (size - 1) '/' with
  | None | (exception Invalid_argument _) -> "."
  | Some 0 -> "/"
  | Some at -> String.sub path 0 (trim at)

(** Creates missing directories privately; returns the system's error code on failure. *)
let rec make_directory path =
  (* Whatever went wrong, another process may have created it meanwhile. *)
  let attempt () = match mkdir path with "" -> None | _ when kind path = 2 -> None | code -> Some code in
  match attempt () with
  | Some "ENOENT" when dirname path <> path -> (
      match make_directory (dirname path) with None -> attempt () | failure -> failure)
  | outcome -> outcome
