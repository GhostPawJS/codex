(** Transport-free Model Context Protocol engine.

    {!handle} never runs a tool itself: it returns a {!Call} that the host executes, synchronously
    on native and possibly asynchronously in JavaScript. *)

let latest = "2026-07-28"
let handshake_versions = [ "2025-11-25"; "2025-06-18"; "2025-03-26"; "2024-11-05" ]
let supported = latest :: handshake_versions

type tool = {
  name : string;
  title : string option;
  description : string;
  schema : Json_schema.t;
  annotations : unit -> Json.t;
}

type t = {
  name : string;
  version : string;
  title : string option;
  instructions : string option;
  tools : unit -> tool list;  (** asked anew by every request *)
  mutable initialized : bool;
}

type call = {
  tool : string;
  input : Json.t;
  finish : Json.t -> is_error:bool -> Json.t;
  crash : string -> Json.t;
}

type reply = Silent | Reply of Json.t | Call of call

let make ~name ~version ~title ~instructions tools =
  { name; version; title; instructions; tools; initialized = false }

let describe ~description ~when_to_use ~when_not_to_use =
  let part label = function Some text when text <> "" -> label ^ text | _ -> "" in
  description ^ part "\n\nUse when: " when_to_use ^ part "\nNot for: " when_not_to_use

let annotations ~read_only ~destructive =
  Json.record
    [
      ("readOnlyHint", Json.boolean read_only);
      ("destructiveHint", Json.boolean destructive);
      ("idempotentHint", Json.boolean read_only);
      ("openWorldHint", Json.boolean false);
    ]

let error ?data id code message =
  Json.record
    [
      ("jsonrpc", Json.text "2.0");
      ("id", id);
      ( "error",
        Json.record
          ([ ("code", Json.int code); ("message", Json.text message) ]
          @ Codec.optional "data" Fun.id data) );
    ]

let parse_error = error Json.null (-32700) "Parse error"
let texts = Json.list Json.text
let tool_json (tool : tool) =
  Json.record
    ((("name", Json.text tool.name) :: Codec.optional "title" Json.text tool.title)
    @ [
        ("description", Json.text tool.description);
        ("inputSchema", tool.schema.json);
        ("annotations", tool.annotations ());
      ])

let content text = ("content", Json.list Fun.id [ Json.record [ ("type", Json.text "text"); ("text", Json.text text) ] ])
let cacheable = [ ("ttlMs", Json.int 60000); ("cacheScope", Json.text "public") ]

let is_request message =
  Json.is_object message
  && Json.is_text (Json.get message "jsonrpc")
  && Json.to_text (Json.get message "jsonrpc") = "2.0"
  && Json.is_text (Json.get message "method")
  && ((not (Json.has message "id"))
     ||
     let id = Json.get message "id" in
     Json.is_null id || Json.is_text id || Json.is_number id)

let handle server message =
  if not (is_request message) then Reply (error Json.null (-32600) "Invalid Request")
  else if not (Json.has message "id") then Silent
  else
    let id = Json.get message "id" and params = Json.get message "params" in
    if not (Json.is_undefined params || Json.is_object params) then
      Reply (error id (-32602) "Invalid params")
    else
      let meta = Json.get params "_meta" in
      let requested = Json.get meta "io.modelcontextprotocol/protocolVersion" in
      let modern = not (Json.is_undefined requested) in
      let info = [ ("name", Json.text server.name); ("version", Json.text server.version) ] in
      let result fields =
        Json.record
          [
            ("jsonrpc", Json.text "2.0");
            ("id", id);
            ( "result",
              Json.record
                (if modern then
                   fields
                   @ [
                       ("resultType", Json.text "complete");
                       ( "_meta",
                         Json.record [ ("io.modelcontextprotocol/serverInfo", Json.record info) ] );
                     ]
                 else fields) );
          ]
      in
      let instructions = Codec.optional "instructions" Json.text server.instructions in
      let known = Json.is_text requested && List.mem (Json.to_text requested) supported in
      let method_ = Json.to_text (Json.get message "method") in
      if modern && not known then
        Reply
          (error id (-32022) "Unsupported protocol version"
             ~data:(Json.record [ ("supported", texts supported); ("requested", requested) ]))
      else if (not modern) && method_ = "initialize" then (
        server.initialized <- true;
        let wanted = Json.get params "protocolVersion" in
        let version =
          if Json.is_text wanted && List.mem (Json.to_text wanted) handshake_versions then wanted
          else Json.text "2025-11-25"
        in
        Reply
          (result
             ([
                ("protocolVersion", version);
                ( "capabilities",
                  Json.record [ ("tools", Json.record [ ("listChanged", Json.boolean false) ]) ] );
                ("serverInfo", Json.record (info @ Codec.optional "title" Json.text server.title));
              ]
             @ instructions)))
      else if not (modern || server.initialized) then
        Reply
          (error id (-32602)
             ("Protocol version required. Supported versions: " ^ Text.concat ", " supported))
      else if
        modern && not (Json.is_object (Json.get meta "io.modelcontextprotocol/clientCapabilities"))
      then Reply (error id (-32602) "clientCapabilities must be an object")
      else
        match method_ with
        | "ping" -> Reply (result [])
        | "server/discover" ->
            Reply
              (result
                 ([
                    ("supportedVersions", texts supported);
                    ("capabilities", Json.record [ ("tools", Json.record []) ]);
                  ]
                 @ instructions @ cacheable))
        | "tools/list" ->
            Reply
              (result
                 (("tools", Json.list tool_json (server.tools ())) :: (if modern then cacheable else [])))
        | "tools/call" -> (
            let name = Json.get params "name" in
            let wanted (tool : tool) = Json.is_text name && Json.to_text name = tool.name in
            match List.find_opt wanted (server.tools ()) with
            | None -> Reply (error id (-32602) ("Unknown tool: " ^ Json.display name))
            | Some tool -> (
                let given = Json.get params "arguments" in
                let input = if Json.is_undefined given then Json.record [] else given in
                let failed text = result [ content text; ("isError", Json.boolean true) ] in
                match Json_schema.validate tool.schema input with
                | _ :: _ as problems -> Reply (failed (Text.concat "\n" problems))
                | [] ->
                    let finish value ~is_error =
                      result
                        ((content (Json.print value)
                         :: (if Json.is_object value then [ ("structuredContent", value) ] else []))
                        @ [ ("isError", Json.boolean is_error) ])
                    in
                    Call { tool = tool.name; input; finish; crash = failed }))
        | _ -> Reply (error id (-32601) "Method not found")

(** The codex server definition. *)
let codex () =
  let publish (tool : Tools.t) =
    {
      name = tool.name;
      title = None;
      description =
        describe ~description:tool.description ~when_to_use:(Some tool.when_to_use)
          ~when_not_to_use:(Some tool.when_not_to_use);
      schema = tool.schema;
      annotations =
        (fun () ->
          annotations ~read_only:tool.read_only ~destructive:(tool.name = "retire_belief"));
    }
  in
  let tools = List.map publish Tools.all in
  make ~name:"ghostpaw-codex" ~version:Version.current ~title:(Some "Codex")
    ~instructions:(Some Manual.instructions)
    (fun () -> tools)
