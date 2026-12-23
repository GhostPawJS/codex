(** The [write] namespace of the npm package. *)

let wants_proximity options = not (Codec.flag_field options "skipProximity")

let addQueryAlias db term alias options = Aliases.add db term alias ~now:(Given.now options)
let removeQueryAlias db term alias = Aliases.remove db term alias

let remember db input options =
  let input = Codec.remember_input input in
  Codec.remembered
    (Remember.run db input ~proximity:(wants_proximity options) ~now:(Given.now options))

let confirmBelief db id options =
  Codec.belief
    (Revise.confirm db id ~provenance:(Given.provenance options) ~now:(Given.now options))

let correctBelief db id input options =
  Codec.corrected
    (Revise.correct db id (Codec.correction input) ~proximity:(wants_proximity options)
       ~now:(Given.now options))

let deferBelief db id until options =
  Codec.belief
    (Revise.defer db id ~until ~provenance:(Given.provenance options) ~now:(Given.now options))

let forgetBelief db id options =
  Codec.belief
    (Revise.forget db id
       ~successor:(Codec.successor_field options)
       ~provenance:(Given.provenance options) ~now:(Given.now options))

(* The ids may come as any iterable, such as a set. *)
let with_listed_ids : Json.t -> Json.t =
  [%mel.raw
    {|input => (Array.isArray(input.beliefIds) ? input : Object.create(input, { beliefIds: { value: Array.from(input.beliefIds ?? []) } }))|}]

let mergeBeliefs db input options =
  let input = with_listed_ids input in
  Codec.belief (Revise.merge db (Codec.merge input) ~now:(Given.now options))

let deleteBelief db id = Json.list Json.int (Revise.erase db id)

let importBeliefs db inputs options =
  if not (Json.is_array inputs) then
    Fault.raise_ Validation "Belief import requires an array."
  else
    Codec.import
      (Import.run db (Json.items inputs) ~decode:Codec.import_item
         ~dry_run:(Codec.flag_field options "dryRun")
         ~now:(Clock.now ()))

let dismissProximityPair db a b options =
  Codec.dismissal (Dismissal.record db a b ~now:(Given.now options))
