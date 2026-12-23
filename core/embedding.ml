(** Local lexical embedding: words and character trigrams hashed into 256 buckets. *)

let dimension = 256
let version = "local-hash-v1"

(* FNV-1a. Buckets only depend on the low byte, so word size and overflow do not matter. *)
let step hash code = (hash lxor code) * 16777619
let basis = 2166136261 land 0xff

let trigram_basis =
  let hash = ref basis in
  List.iter (fun code -> hash := step !hash code land 0xff) [ 116; 114; 105; 58 ] (* "tri:" *);
  !hash

let add_token buckets token weight =
  let length = Text.length token in
  let hash = ref basis in
  for i = 0 to length - 1 do
    hash := step !hash (Text.code token i) land 0xff
  done;
  Array.unsafe_set buckets !hash (Array.unsafe_get buckets !hash +. (2. *. weight));
  for i = 0 to length - 3 do
    let h = step trigram_basis (Text.code token i) land 0xff in
    let h = step h (Text.code token (i + 1)) land 0xff in
    let h = step h (Text.code token (i + 2)) land 0xff in
    Array.unsafe_set buckets h (Array.unsafe_get buckets h +. weight)
  done

(** Embeds normalized tokens; [weight] defaults every token to 1. *)
let of_tokens ?weight tokens =
  let buckets = Array.make dimension 0. in
  (match weight with
  | None -> List.iter (fun token -> add_token buckets token 1.) tokens
  | Some weight -> List.iter (fun token -> add_token buckets token (weight token)) tokens);
  Vec.unit_of buckets
