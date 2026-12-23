(** Closed vocabularies of the belief model and their stored names. *)

type source = Explicit | Observed | Distilled | Inferred
type category = Preference | Fact | Procedure | Capability | Custom
type strength = Strong | Fading | Faint
type flag = Stale | Fading_freshness | Single_evidence | Unstable | Low_trust | Gap

let sources = [ Explicit; Observed; Distilled; Inferred ]
let categories = [ Preference; Fact; Procedure; Capability; Custom ]

let source_name = function
  | Explicit -> "explicit"
  | Observed -> "observed"
  | Distilled -> "distilled"
  | Inferred -> "inferred"

let category_name = function
  | Preference -> "preference"
  | Fact -> "fact"
  | Procedure -> "procedure"
  | Capability -> "capability"
  | Custom -> "custom"

let strength_name = function Strong -> "strong" | Fading -> "fading" | Faint -> "faint"

let flag_name = function
  | Stale -> "stale"
  | Fading_freshness -> "fading"
  | Single_evidence -> "single_evidence"
  | Unstable -> "unstable"
  | Low_trust -> "low_trust"
  | Gap -> "gap"

let source_names = List.map source_name sources
let category_names = List.map category_name categories

let source_of_name = function
  | "explicit" -> Some Explicit
  | "observed" -> Some Observed
  | "distilled" -> Some Distilled
  | "inferred" -> Some Inferred
  | _ -> None

let category_of_name = function
  | "preference" -> Some Preference
  | "fact" -> Some Fact
  | "procedure" -> Some Procedure
  | "capability" -> Some Capability
  | "custom" -> Some Custom
  | _ -> None

(** Certainty assigned when the caller states none. *)
let initial_certainty = function
  | Explicit -> 0.9
  | Observed -> 0.8
  | Distilled -> 0.6
  | Inferred -> 0.5

(** Attention weight of a flag inside the review priority. *)
let flag_weight = function
  | Stale -> 1.
  | Fading_freshness -> 0.8
  | Single_evidence -> 0.7
  | Unstable -> 0.9
  | Low_trust -> 0.6
  | Gap -> 0.5
