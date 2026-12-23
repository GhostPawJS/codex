(** Result limits: like SQL and JavaScript callers expect, a negative limit counts from the end. *)

let[@tail_mod_cons] rec take n = function x :: rest when n > 0 -> x :: take (n - 1) rest | _ -> []

(** A limit as [Array.slice] understands it: whole, and nothing for something that is no number.
    Lists are far shorter than the bound, which keeps later sums in range. *)
let whole limit =
  let bound = 1_073_741_824. in
  if limit <> limit then 0 else int_of_float (Num.max (-.bound) (Num.min bound limit))

let first limit list = if limit >= 0 then take limit list else take (List.length list + limit) list
