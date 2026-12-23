(* Prints the platform name shown by --version, in Node.js spelling. *)
let () =
  let system = if Sys.argv.(1) = "macosx" then "darwin" else "linux" in
  let machine = if Sys.argv.(2) = "amd64" then "x64" else Sys.argv.(2) in
  Printf.printf "let name = %S\n" (system ^ "-" ^ machine)
