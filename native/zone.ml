(** The process time zone. *)

external seconds : (float[@unboxed]) -> (float[@unboxed]) = "codex_zone_byte" "codex_zone_offset"
[@@noalloc]

external abbreviation : (float[@unboxed]) -> string = "codex_zone_name_byte" "codex_zone_name"

(** Whether [TZ] is a name like [Europe/Berlin], not a path or a rule like [EST5EDT,M3.2.0/2,M11.1.0/2]. *)
let is_name zone =
  String.contains zone '/'
  && (not (String.contains zone ','))
  && not (List.exists (fun prefix -> String.starts_with ~prefix zone) [ "/"; ":/"; "." ])

(** Whether [TZ] names a zone on a system that has no zone files, where all times would be in UTC. *)
let is_missing () =
  match Sys.getenv_opt "TZ" with
  (* These are right without zone files. *)
  | Some ("Etc/UTC" | "Etc/UCT" | "Etc/GMT" | "Etc/Zulu" | "Etc/Universal" | "Etc/Greenwich") -> false
  | Some zone when is_name zone && Sys.getenv_opt "TZDIR" = None ->
      not
        (List.exists Sys.file_exists
           [ "/usr/share/zoneinfo"; "/share/zoneinfo"; "/etc/zoneinfo"; "/var/db/timezone/zoneinfo" ])
  | _ -> false

(** Milliseconds local time is ahead of UTC at an instant. *)
let offset time = seconds (floor (time /. 1000.)) *. 1000.

(* Only North American zones have customary English abbreviations; "CST" alone would be ambiguous. *)
let customary =
  [
    ("HST", -10); ("HDT", -9); ("HAST", -10); ("HADT", -9); ("AKST", -9); ("AKDT", -8); ("PST", -8); ("PDT", -7); ("MST", -7);
    ("MDT", -6); ("CST", -6); ("CDT", -5); ("EST", -5); ("EDT", -4); ("AST", -4); ("ADT", -3);
  ]

external real_path : string -> string = "codex_realpath"

(** The IANA name of the zone, as far as the system tells. *)
let identifier =
  let read () =
    match Sys.getenv_opt "TZ" with
    | Some zone when String.starts_with ~prefix:":" zone -> String.sub zone 1 (String.length zone - 1)
    | Some zone -> zone
    | None -> ( match real_path "/etc/localtime" with path -> path | exception _ -> "")
  in
  fun suffixes ->
    let zone = read () in
    List.exists (fun suffix -> String.ends_with ~suffix zone) suffixes

(* Mexico's zone, unlike Mountain Time, is only known by its offset. Two cities changed sides. *)
let chihuahua_left = 1_669_788_000_000.

(** Where the customary names of ICU differ from those of the zone files. *)
let corrected abbreviation time =
  match abbreviation with
  | "MST" | "MDT" ->
      if
        identifier
          [
            "/Hermosillo"; "/Mazatlan"; "/BajaSur"; "/Whitehorse"; "/Dawson"; "Canada/Yukon";
          ]
        || (time < chihuahua_left && identifier [ "/Chihuahua"; "/Ciudad_Juarez" ])
      then ""
      else abbreviation
  | "HST" when identifier [ "/Adak"; "/Atka"; "US/Aleutian" ] -> "HAST"
  | "HDT" when identifier [ "/Adak"; "/Atka"; "US/Aleutian" ] -> "HADT"
  | "+00" | "-00" when identifier [ "/Troll" ] -> "GMT"
  | "UTC" when Sys.getenv_opt "TZ" = Some "" -> ""
  | _ -> abbreviation

(** Short English zone name: [EST], [UTC], [GMT+5:30]. *)
let name time =
  let at = floor (time /. 1000.) in
  let abbreviation = corrected (abbreviation at) time and minutes = int_of_float (seconds at) / 60 in
  if abbreviation = "UTC" then "UTC"
  else if List.assoc_opt abbreviation customary = Some (minutes / 60) then abbreviation
  else if minutes = 0 then if abbreviation = "GMT" then "GMT" else "GMT+0"
  else
    let hours = abs minutes / 60 and rest = abs minutes mod 60 in
    (if minutes < 0 then "GMT-" else "GMT+")
    ^ string_of_int hours
    ^ if rest = 0 then "" else Printf.sprintf ":%02d" rest
