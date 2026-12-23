(* The released Linux binaries are static, which has to be asked for with CODEX_STATIC=1, and at a
   fixed address: OCaml's startup code crashes in static-pie executables on x86-64. macOS only ever
   allows its own libSystem. *)
let () =
  print_string
    (match (Sys.argv.(1), Sys.argv.(2)) with
    | "macosx", _ -> "(-ccopt -dead_strip)"
    | _, "1" -> "(-ccopt -static -ccopt -no-pie)"
    | _ -> "()")
