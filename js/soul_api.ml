(** The [soul] namespace of the npm package. *)

let trait (trait : Soul.trait) =
  Json.record
    [ ("principle", Json.text trait.principle); ("provenance", Json.text trait.provenance) ]

let codexSoulEssence = Soul.essence
let codexSoulTraits = Json.list trait Soul.traits

let codexSoul =
  Json.record
    [
      ("slug", Json.text Soul.warden.slug);
      ("name", Json.text Soul.warden.name);
      ("description", Json.text Soul.warden.description);
      ("essence", Json.text codexSoulEssence);
      ("traits", codexSoulTraits);
    ]

let renderCodexSoulPromptFoundation soul =
  let soul = Given.default codexSoul soul in
  let text name = Json.display (Json.get soul name) in
  Soul.render
    {
      slug = text "slug";
      name = text "name";
      description = text "description";
      essence = text "essence";
      traits =
        List.map
          (fun trait ->
            {
              Soul.principle = Json.display (Json.get trait "principle");
              provenance = Json.display (Json.get trait "provenance");
            })
          (Json.items (Json.get soul "traits"));
    }
