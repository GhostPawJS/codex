import { readFileSync } from 'node:fs';
import { skills, tools } from '@ghostpaw/codex';

const pkg = JSON.parse(readFileSync(new URL('../../package.json', import.meta.url), 'utf8'));
// The newest released server.mcpb. The Release workflow re-points it at the new tag's asset before
// publishing to the MCP Registry; after a release, update mcpb/release.json to that release.
const mcpbRelease = JSON.parse(
	readFileSync(new URL('../../mcpb/release.json', import.meta.url), 'utf8'),
);
export const config = {
	slug: 'codex',
	workflows: skills.codexSkills,
	manifest: {
		name: 'ghostpaw-codex',
		version: pkg.version,
		description:
			'Local belief and memory engine with evidence, certainty, and honest revision history.',
		author: pkg.author,
		homepage: pkg.homepage,
		repository: pkg.repository.url,
		license: pkg.license,
		keywords: pkg.keywords,
		server: 'ghostpaw-codex',
		packageName: pkg.name,
		mcpName: 'io.github.GhostPawJS/codex',
		title: 'GhostPaw Codex',
		websiteUrl: pkg.homepage,
		environment: [
			{
				name: 'GHOSTPAW_CODEX_DB',
				description: 'SQLite database path (default: ~/.ghostpaw/codex.db)',
			},
		],
		mcpb: {
			url: `https://github.com/GhostPawJS/codex/releases/download/v${mcpbRelease.version}/server.mcpb`,
			fileSha256: mcpbRelease.fileSha256,
		},
	},
};

export const mcpbSpec = {
	...config.manifest,
	longDescription:
		'Local belief and memory engine with evidence, certainty, and revision history. Stores data in a local SQLite database.',
	documentation: 'https://github.com/GhostPawJS/codex/blob/main/README.md',
	support: pkg.bugs.url,
	entryPoint: 'server/mcp-server.js',
	env: { GHOSTPAW_CODEX_DB: `\${user_config.db_path}` },
	userConfig: {
		db_path: {
			type: 'string',
			title: 'Database path',
			description: 'Path to the local SQLite database.',
			required: false,
			default: `\${HOME}/.ghostpaw/codex.db`,
		},
	},
	tools: tools.codexTools.map(({ name, description }) => ({ name, description })),
};
