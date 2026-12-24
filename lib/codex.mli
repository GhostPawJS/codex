(** Beliefs that an agent holds: captured with their certainty and origin, found again by hybrid
    search, and revised without losing what was believed before.

    {[
      Codex.with_open "beliefs.db" (fun db ->
          let { Codex.belief; _ } =
            Codex.remember db ~source:Explicit ~category:Preference "Karo: prefers green tea"
          in
          ignore (Codex.confirm db belief.id);
          List.iter
            (fun (hit : Codex.hit) -> print_endline hit.belief.claim)
            (Codex.recall db "what tea does karo like"))
    ]}

    The same engine is behind the [ghostpaw-codex] command line and npm package, and all of them may
    use a database at the same time. Times are milliseconds since 1970; [now] defaults to the clock.
    Every function may raise the exceptions below. An exception from a signal handler, such as a
    timeout, undoes the write it interrupts, unless that was just completed, and leaves the
    connection usable. Define an exception of your own for that: [Failure], [Not_found] and the
    other predefined ones can be mistaken for errors of OCaml. *)

(** {1 Databases} *)

(** A connection. It may move between domains and threads, but serves one of them at a time. Every
    domain or thread that works at the same time needs its own. *)
type t

(** Opens a database for reading and writing. Creates the file, readable for its owner only, and its
    folder; brings the schema of an older one up to date. [":memory:"] is a private database. *)
val open_ : string -> t

val close : t -> unit

(** Closes the database whatever happens. *)
val with_open : string -> (t -> 'a) -> 'a

(** Reads a consistent state of an existing database without changing or creating any file. The
    function is run again if the file changes meanwhile, so it must do nothing but read. *)
val with_snapshot : string -> (t -> 'a) -> 'a

(** All or nothing: an exception undoes every write made meanwhile. Transactions nest. *)
val transaction : t -> (unit -> 'a) -> 'a

(** {1 Errors} *)

type error = Codex_engine.Fault.code =
  | Conflict
  | Invariant
  | Not_found  (** also names the successor of a superseded belief *)
  | State
  | Validation

exception Error of error * string

(** SQLite failed: its extended result code and message. *)
exception Storage of int * string

(** Anything else that cannot be done, such as using a closed database or reading one that does not
    exist. *)
exception Refused of string

(** {1 Beliefs} *)

type source = Codex_engine.Kinds.source =
  | Explicit  (** stated by a person; starts out at certainty 0.9 *)
  | Observed  (** 0.8 *)
  | Distilled  (** 0.6 *)
  | Inferred  (** 0.5 *)

type category = Codex_engine.Kinds.category = Preference | Fact | Procedure | Capability | Custom

type belief = Codex_engine.Belief.t = {
  id : int;
  claim : string;
  normalized : string;  (** lowercase words; equal ones make a duplicate *)
  certainty : float;  (** 0.1 to 0.99; other values from 0 to 1 are stored as the nearest of these *)
  evidence : int;  (** how often it was stated or confirmed *)
  source : source;
  category : category;
  created_at : float;
  verified_at : float;
  superseded_by : int option;  (** its own id once it is forgotten without a successor *)
  provenance : string option;  (** the latest origin *)
  origins : string list;  (** all of them *)
  deferred_until : float option;
  topic : string option;
  freshness : float;  (** 1 when just verified, fading towards 0 *)
}

type near = Codex_engine.Proximity.near = { belief : belief; similarity : float }

(** {1 Writing} *)

type remembered = Codex_engine.Remember.result = {
  belief : belief;
  duplicate : bool;  (** an active belief already said the same and was returned *)
  proximity : near list;  (** similar beliefs that may need a revision *)
}

(** Captures a claim. [certainty] defaults to that of its source. [allow_duplicate] stores the claim
    even if it is known, and [proximity:false] saves the search for similar ones. *)
val remember :
  t ->
  ?now:float ->
  ?certainty:float ->
  ?provenance:string ->
  ?topic:string ->
  ?allow_duplicate:bool ->
  ?proximity:bool ->
  source:source ->
  category:category ->
  string ->
  remembered

(** One more piece of evidence: raises certainty and renews freshness. *)
val confirm : t -> ?now:float -> ?provenance:string -> int -> belief

type corrected = Codex_engine.Revise.corrected = {
  belief : belief;
  superseded_id : int;  (** the belief's own id if the correction changed nothing *)
  proximity : near list;
}

(** Replaces a belief by a new claim; the old one stays in its lineage. What is not given is taken
    over, except the certainty. Unlike {!remember}, it accepts a blank
    claim. *)
val correct :
  t ->
  ?now:float ->
  ?source:source ->
  ?category:category ->
  ?certainty:float ->
  ?provenance:string ->
  ?topic:string ->
  ?proximity:bool ->
  int ->
  string ->
  corrected

(** Joins beliefs into [successor], which keeps its claim and category whatever is given for them, or
    else into a new one that says [claim]; without one, it says all their claims, joined by [" / "]. *)
val merge :
  t ->
  ?now:float ->
  ?claim:string ->
  ?source:source ->
  ?category:category ->
  ?certainty:float ->
  ?provenance:string ->
  ?topic:string ->
  ?successor:int ->
  int list ->
  belief

(** Keeps a belief out of {!flags} until a time. *)
val defer : t -> ?now:float -> ?provenance:string -> until:float -> int -> belief

(** Retires a belief, which stays in the history. *)
val forget : t -> ?now:float -> ?provenance:string -> ?successor:int -> int -> belief

(** Deletes a belief and its whole lineage for good; returns the ids. *)
val delete : t -> int -> int list

type item = Codex_engine.Remember.input = {
  claim : string;
  source : source;
  category : category;
  certainty : float option;
  provenance : string option;
  topic : string option;
  allow_duplicate : bool;
}

type imported_item = Codex_engine.Import.item = {
  index : int;
  id : int option;
  duplicate : bool;
  error : string option;
}

type imported = Codex_engine.Import.result = {
  committed : bool;
  dry_run : bool;
  items : imported_item list;
}

(** Captures all items, or none if one of them fails. *)
val import : t -> ?now:float -> ?dry_run:bool -> item list -> imported

type dismissal = Codex_engine.Dismissal.t = {
  belief_a : int;
  belief_b : int;
  count : int;
  resurface_after : float;
}

(** Judges two similar beliefs unrelated, which hides them from each other for a while. *)
val dismiss : t -> ?now:float -> int -> int -> dismissal

(** {1 Reading} *)

type hit = Codex_engine.Recall.hit = {
  belief : belief;
  lexical_rank : int option;
  semantic_rank : int;
  lexical_rrf : float;
  semantic_rrf : float;
  similarity : float;
  weight : float;
  score : float;
}

(** Finds beliefs by their words, best first. [prefix] is how the claim must begin. [raw] takes the
    query as an FTS5 expression. *)
val recall :
  t ->
  ?now:float ->
  ?limit:int ->
  ?min_score:float ->
  ?topic:string ->
  ?category:category ->
  ?source:source ->
  ?prefix:string ->
  ?raw:bool ->
  string ->
  hit list

val find : t -> ?now:float -> int -> belief option

(** Active beliefs by id. [limit] defaults to 20. *)
val list : t -> ?now:float -> ?limit:int -> ?topic:string -> unit -> belief list

(** Everything a belief replaced or was replaced by, oldest first, itself included. *)
val lineage : t -> ?now:float -> int -> belief list

(** Active beliefs similar to an active one. *)
val proximity : t -> ?now:float -> ?limit:int -> ?threshold:float -> int -> near list

type flag = Codex_engine.Kinds.flag =
  | Stale
  | Fading_freshness
  | Single_evidence
  | Unstable  (** corrected repeatedly *)
  | Low_trust
  | Gap  (** the only one of its category *)

type flagged = Codex_engine.Review.flagged = {
  belief : belief;
  reasons : flag list;
  priority : float;
  depth : int;
}

(** Beliefs that deserve a review, most urgent first. *)
val flags : t -> ?now:float -> unit -> flagged list

type entry = Codex_engine.Review.entry = {
  id : int;
  kind : string;  (** such as [remembered], [confirmed], [revised] or [forgotten] *)
  at : float;
  claim : string;
}

(** The latest changes. [limit] defaults to 20. *)
val log : t -> ?limit:int -> unit -> entry list

type strength = Codex_engine.Kinds.strength = Strong | Fading | Faint

type status = Codex_engine.Review.status = {
  active : int;
  total : int;
  unconfirmed : int;
  integrity : float;  (** percentage of strong beliefs *)
  strengths : (strength * int) list;
  by_source : (source * int) list;
  by_category : (category * int) list;
  certainty_bands : (string * int) list;
  evidence_bands : (string * int) list;
  average_certainty : float;
  average_freshness : float;
  prefixes : (string * int) list option;
}

(** [by_prefix] also counts the entities before the colon of claims. *)
val status : t -> ?now:float -> ?by_prefix:bool -> unit -> status

type trends = Codex_engine.Review.trends = {
  growing : (string * int) list;
  alerts : string list;
  revised_high_certainty : int;
  repeatedly_revised : int;
}

val trends : t -> trends

type pair = Codex_engine.Review.pair = {
  a : int;
  b : int;
  claim_a : string;
  claim_b : string;
  similarity : float;
}

(** The most similar pairs of active beliefs about one entity, or with [cross_entity] of any. *)
val duplicates : t -> ?now:float -> ?limit:int -> ?cross_entity:bool -> unit -> pair list

(** {1 Query aliases} *)

type alias = Codex_engine.Aliases.t = { term : string; alias : string; created_at : float }

(** Has searches for [term] look for [alias] as well; both are single words. *)
val add_alias : t -> ?now:float -> string -> string -> unit

(** Whether there was one to remove. *)
val remove_alias : t -> string -> string -> bool

val aliases : t -> alias list

(** {1 Tools for agents} — the ones that the MCP server offers. JSON goes in and out as text. *)

type tool = { name : string; description : string; input_schema : string; read_only : bool }

val tools : tool list

(** What the tool answers. An [Error] is an answer as well, which tells the agent what to mend.
    Raises {!Refused} for a name that is not in {!tools} and for text that is no JSON. *)
val call_tool : t -> name:string -> string -> (string, string) result
