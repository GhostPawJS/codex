(** The process time zone. *)

type date

external date : float -> date = "Date" [@@mel.new]
external behind : date -> float = "getTimezoneOffset" [@@mel.send]

(** Milliseconds local time is ahead of UTC at an instant. *)
let offset time = behind (date time) *. -60_000.

(** Short zone name in the process locale: [EST], [UTC], [GMT+1]. *)
let name : float -> string =
  [%mel.raw
    {|time => new Intl.DateTimeFormat(undefined, { timeZoneName: 'short' })
	.formatToParts(time).find(part => part.type === 'timeZoneName')?.value ?? ''|}]
