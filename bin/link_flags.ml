(* Linux release builds are static, and at a fixed address: OCaml's startup code crashes in
   static-pie executables on x86-64. macOS only ever allows its own libSystem. *)
let () =
  print_string
    (match (Sys.argv.(1), Sys.argv.(2)) with
    | "macosx", _ -> "(-ccopt -dead_strip)"
    | _, "release" -> "(-ccopt -static -ccopt -no-pie)"
    | _ -> "()")
