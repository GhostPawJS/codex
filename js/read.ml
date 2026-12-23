(** The [read] namespace of the npm package. *)

let getBeliefDetail db id now =
  Given.nullable
    (fun (detail, _) -> Codec.detail detail)
    (Review.detail db id ~now:(Given.time now))

let getBeliefLineage db id now = Codec.beliefs (Store.lineage db id ~now:(Given.time now))
let getStatus db now = Codec.status (Review.status db ~by_prefix:false ~now:(Given.time now))
let getTrends db = Codec.trends (Review.trends db)

let listBeliefProximity db id limit threshold now =
  let limit = Slice.whole (Json.to_number (Given.default (Json.int Proximity.default_limit) limit)) in
  let threshold = Json.to_number (Given.default (Json.number Proximity.threshold) threshold) in
  Codec.nearby (Proximity.list db id ~limit ~threshold ~now:(Given.time now))

let listBeliefs db options =
  let limit = Option.value (Codec.number_field options "limit") ~default:Review.default_limit in
  let topic = Json.get options "topic" in
  (* As in SQL, nothing equals null. *)
  if Json.is_null topic then Codec.beliefs []
  else
    Codec.beliefs
      (Review.list db ~topic:(Codec.text_field options "topic") ~limit ~now:(Given.now options))

let listFlags db now = Codec.flags (Review.flags db ~now:(Given.time now))

let listLog db limit =
  Codec.log (Review.log db ~limit:(Json.to_number (Given.default (Json.number Review.default_limit) limit)))

let listQueryAliases db = Json.list Codec.alias (Aliases.list db)

let recall db query options =
  let options = Given.default (Json.record []) options in
  (* Callers may filter by names that do not exist; no belief has them. *)
  let is_unknown name of_name =
    match Codec.text_field options name with
    | None | Some "" -> false
    | Some value -> Option.is_none (of_name value)
  in
  let search options =
    (Recall.search db query (Codec.recall_options options) ~now:(Given.now options)).hits
  in
  if is_unknown "category" Kinds.category_of_name || is_unknown "source" Kinds.source_of_name then (
    let unfiltered : Json.t -> Json.t =
      [%mel.raw "options => ({ ...options, category: undefined, source: undefined })"]
    in
    ignore (search (unfiltered options));
    Codec.hits [])
  else Codec.hits (search options)
