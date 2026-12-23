(** Guards shared by every write. *)

let topic = function
  | Some topic when Text.is_blank topic ->
      Fault.raise_ Validation "Topic must be a non-empty string."
  | _ -> ()

let claim claim = if Text.is_blank claim then Fault.raise_ Validation "Belief claim must not be empty."

(** [is_text] is false for the display of something else, which never names one. *)
let source ?(is_text = true) name =
  match if is_text then Kinds.source_of_name name else None with
  | Some source -> source
  | None ->
      Fault.raise_ Validation
        ("Unsupported belief source: " ^ name ^ ". Valid sources: "
        ^ Text.concat ", " Kinds.source_names
        ^ ".")

let category ?(is_text = true) name =
  match if is_text then Kinds.category_of_name name else None with
  | Some category -> category
  | None -> Fault.raise_ Validation ("Unsupported belief category: " ^ name ^ ".")

(** Certainty is a bounded estimate: never zero, never one. *)
let certainty value =
  if value >= 0. && value <= 1. then Num.min 0.99 (Num.max 0.1 value)
  else Fault.raise_ Validation "Certainty must be a finite number between 0 and 1."
