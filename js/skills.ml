(** The [skills] namespace of the npm package. *)

let to_json (guide : Guides.t) =
  Json.record
    [
      ("name", Json.text guide.name);
      ("description", Json.text guide.description);
      ("content", Json.text guide.content);
    ]

let codexSkills = Json.list to_json Guides.all
let listCodexSkills () = Json.of_array (Array.copy (Json.to_array codexSkills))

let getCodexSkillByName name =
  Given.nullable Fun.id
    (List.find_opt (fun skill -> Json.to_text (Json.get skill "name") = name) (Json.items codexSkills))

let defineCodexSkill (skill : Json.t) = skill
let skill = getCodexSkillByName
let batchIngestWithDeduplicationSkill = skill "batch-ingest-with-deduplication"
let captureBeliefsWellSkill = skill "capture-beliefs-well"
let correctBeliefLineageHonestlySkill = skill "correct-belief-lineage-honestly"
let deferBeliefsPendingOutcomesSkill = skill "defer-beliefs-pending-outcomes"
let diagnoseDecliningIntegritySkill = skill "diagnose-declining-integrity"
let directSupersessionBetweenBeliefsSkill = skill "direct-supersession-between-beliefs"
let dismissFalseProximityPairsSkill = skill "dismiss-false-proximity-pairs"
let eraseBeliefsForPrivacySkill = skill "erase-beliefs-for-privacy"
let handleAmbiguousBeliefUpdatesSkill = skill "handle-ambiguous-belief-updates"
let monitorPortfolioHealthSkill = skill "monitor-portfolio-health"
let preRegisterBeliefsBeforeDecisionsSkill = skill "pre-register-beliefs-before-decisions"
let processStaleBeliefsSkill = skill "process-stale-beliefs"
let resolveNearDuplicateBeliefsSkill = skill "resolve-near-duplicate-beliefs"
let reviewFlagsBatchSkill = skill "review-flags-batch"
let runCalibrationPassSkill = skill "run-calibration-pass"
let searchAndRetrieveBeliefsSkill = skill "search-and-retrieve-beliefs"
let upgradeSourceEvidenceSkill = skill "upgrade-source-evidence"
