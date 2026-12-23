(** Runs the command line; [serve] takes over for the MCP server. *)

let set_exit_code : int -> unit = [%mel.raw "code => { process.exitCode = code; }"]

let run (serve : string option -> unit) =
  match Cli.run (Host.argv ()) with
  | Exit code -> set_exit_code code
  | Serve_mcp path -> serve path
