/** The `skills` namespace: workflow guides for agents. */

declare const batchIngestWithDeduplicationSkill: {
	name: string;
	description: string;
	content: string;
};

declare const captureBeliefsWellSkill: {
	name: string;
	description: string;
	content: string;
};

declare const correctBeliefLineageHonestlySkill: {
	name: string;
	description: string;
	content: string;
};

declare const deferBeliefsPendingOutcomesSkill: {
	name: string;
	description: string;
	content: string;
};

declare const diagnoseDecliningIntegritySkill: {
	name: string;
	description: string;
	content: string;
};

declare const directSupersessionBetweenBeliefsSkill: {
	name: string;
	description: string;
	content: string;
};

declare const dismissFalseProximityPairsSkill: {
	name: string;
	description: string;
	content: string;
};

declare const eraseBeliefsForPrivacySkill: {
	name: string;
	description: string;
	content: string;
};

declare const handleAmbiguousBeliefUpdatesSkill: {
	name: string;
	description: string;
	content: string;
};

declare const monitorPortfolioHealthSkill: {
	name: string;
	description: string;
	content: string;
};

declare const preRegisterBeliefsBeforeDecisionsSkill: {
	name: string;
	description: string;
	content: string;
};

declare const processStaleBeliefsSkill: {
	name: string;
	description: string;
	content: string;
};

declare const resolveNearDuplicateBeliefsSkill: {
	name: string;
	description: string;
	content: string;
};

declare const reviewFlagsBatchSkill: {
	name: string;
	description: string;
	content: string;
};

declare const runCalibrationPassSkill: {
	name: string;
	description: string;
	content: string;
};

declare const searchAndRetrieveBeliefsSkill: {
	name: string;
	description: string;
	content: string;
};

declare const codexSkills: {
	name: string;
	description: string;
	content: string;
}[];

declare function listCodexSkills(): {
	name: string;
	description: string;
	content: string;
}[];

declare function getCodexSkillByName(name: string): {
	name: string;
	description: string;
	content: string;
} | null;

interface CodexSkill {
	name: string;
	description: string;
	content: string;
}

type CodexSkillRegistry = readonly CodexSkill[];

declare function defineCodexSkill<TSkill extends CodexSkill>(skill: TSkill): TSkill;

declare const upgradeSourceEvidenceSkill: {
	name: string;
	description: string;
	content: string;
};

export {
	batchIngestWithDeduplicationSkill,
	captureBeliefsWellSkill,
	codexSkills,
	correctBeliefLineageHonestlySkill,
	deferBeliefsPendingOutcomesSkill,
	defineCodexSkill,
	diagnoseDecliningIntegritySkill,
	directSupersessionBetweenBeliefsSkill,
	dismissFalseProximityPairsSkill,
	eraseBeliefsForPrivacySkill,
	getCodexSkillByName,
	handleAmbiguousBeliefUpdatesSkill,
	listCodexSkills,
	monitorPortfolioHealthSkill,
	preRegisterBeliefsBeforeDecisionsSkill,
	processStaleBeliefsSkill,
	resolveNearDuplicateBeliefsSkill,
	reviewFlagsBatchSkill,
	runCalibrationPassSkill,
	searchAndRetrieveBeliefsSkill,
	upgradeSourceEvidenceSkill,
};
export type { CodexSkill, CodexSkillRegistry };
