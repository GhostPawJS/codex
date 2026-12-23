(** The [@ghostpaw/codex/mcp] entry: the engine of {!Mcp} behind promises. *)

let codexMcpInstructions = Manual.instructions
let latest = Mcp.latest
let supported = Json.list Json.text Mcp.supported

external lift : 'a -> 'a Js.Promise.t = "resolve" [@@mel.scope "Promise"]
external and_then : 'a Js.Promise.t -> ('a -> 'b Js.Promise.t) -> 'b Js.Promise.t = "then" [@@mel.send]

external settle : 'a Js.Promise.t -> ('a -> 'b) -> (Json.t -> 'b) -> 'b Js.Promise.t = "then"
[@@mel.send]

type runner = string -> Json.t -> (Json.t * bool) Js.Promise.t

(** A server object: [handleMessage] takes parsed JSON, [handleLine] one line of text. *)
let server engine (run : runner) =
  let message_of error = try Fault.throw error with caught -> Fault.message caught in
  let handle message =
    match Mcp.handle engine message with
    | Mcp.Silent -> lift Json.undefined
    | Reply json -> lift json
    | Call { tool; input; finish; crash } ->
        (* Printing the value belongs to the guarded part: it may be circular. *)
        settle
          (settle (run tool input) (fun (value, is_error) -> finish value ~is_error) Fault.throw)
          Fun.id
          (fun error -> crash (message_of error))
  in
  let wrap : (Json.t -> Json.t Js.Promise.t) -> Json.t -> Json.t =
    [%mel.raw
      {|(handle, parseError) => ({
	handleMessage: async message => handle(message),
	handleLine: async line => {
		let message;
		try {
			message = JSON.parse(line);
		} catch {
			return JSON.stringify(parseError);
		}
		const response = await handle(message);
		return response === undefined ? undefined : JSON.stringify(response);
	},
})|}]
  in
  wrap handle Mcp.parse_error

let createMcpServer options =
  let text json name =
    match Codec.text_field json name with Some "" -> None | found -> found
  in
  let tools () = Json.items (Json.get options "tools") in
  let name_of tool = Json.to_text (Json.get tool "name") in
  let describe tool : Mcp.tool =
    let read_only = Json.is_truthy (Json.get tool "readOnly") in
    let annotate : Json.t -> Json.t -> Json.t =
      [%mel.raw "(options, tool) => options.annotations?.(tool)"]
    in
    {
      name = name_of tool;
      title = text tool "title";
      description =
        Mcp.describe
          ~description:(Json.to_text (Json.get tool "description"))
          ~when_to_use:(text tool "whenToUse") ~when_not_to_use:(text tool "whenNotToUse");
      schema = Json_schema.of_json (Json.get tool "inputSchema");
      annotations =
        (fun () ->
          let given = annotate options tool in
          if Json.is_nullish given then Mcp.annotations ~read_only ~destructive:(not read_only)
          else given);
    }
  in
  let engine =
    Mcp.make
      ~name:(Json.to_text (Json.get options "name"))
      ~version:(Json.to_text (Json.get options "version"))
      ~title:(text options "title") ~instructions:(text options "instructions")
      (fun () -> List.map describe (tools ()))
  in
  let open_context : Json.t -> Json.t Js.Promise.t =
    [%mel.raw "options => Promise.resolve().then(options.context)"]
  in
  let invoke : Json.t -> Json.t -> Json.t -> Json.t Js.Promise.t =
    [%mel.raw "async (tool, context, input) => tool.handler(context, input)"]
  in
  let is_error : Json.t -> Json.t -> bool =
    [%mel.raw
      {|(options, value) => options.isErrorResult
	? options.isErrorResult(value)
	: typeof value === 'object' && value !== null && 'ok' in value && value.ok === false|}]
  in
  let context = ref None in
  server engine (fun name input ->
      let tool = List.find (fun tool -> name_of tool = name) (tools ()) in
      let opened =
        match !context with
        | Some opened -> opened
        | None ->
            let opened = open_context options in
            context := Some opened;
            opened
      in
      and_then
        (and_then opened (fun context -> invoke tool context input))
        (fun value -> lift (value, is_error options value)))

(** A codex server on the caller's connection, or on its own database file. *)
let own options =
  let db : Db.t option = [%mel.raw "options?.db"] in
  let session = Session.open_ (Codec.text_field options "dbPath") in
  let call : runner =
    match db with
    | Some db ->
        fun name input ->
          let tool = List.find (fun (tool : Tools.t) -> tool.name = name) Tools.all in
          let result = tool.run db input in
          lift (Tool.to_json result, not (Tool.is_ok result))
    | None ->
        let guarded : (unit -> 'a) -> 'a Js.Promise.t = [%mel.raw "async run => run()"] in
        fun name input -> guarded (fun () -> Session.call session name input)
  in
  (server (Mcp.codex ()) call, fun () -> Session.close session)

let createCodexMcpServer options = fst (own options)
