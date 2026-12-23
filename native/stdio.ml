(** Serves the Model Context Protocol over standard input and output, one JSON message a line. *)

let send json =
  Host.out (Json.print json ^ "\n");
  Host.flush ()

let respond server call line =
  if not (Text.is_blank line) then
    match
      match Json.parse line with
      | exception _ -> Mcp.Reply Mcp.parse_error
      | message -> Mcp.handle server message
    with
    | Silent -> ()
    | Reply json -> send json
    | Call c -> (
        match call c.tool c.input with
        | value, is_error -> send (c.finish value ~is_error)
        | exception error -> send (c.crash (Fault.message error)))

let serve path =
  let server = Mcp.codex () and session = Session.open_ path in
  let rec loop () =
    match if Host.is_mute () then None else Host.read_line () with
    | None -> Session.close session
    | Some line ->
        respond server (Session.call session) line;
        loop ()
  in
  loop ()
