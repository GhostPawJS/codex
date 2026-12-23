import assert from 'node:assert/strict';
import { test } from 'node:test';
import { codexSkills, codexSoulTraits, codexTools } from '../support/api.ts';
import { renderSkillMarkdown } from '../support/core.ts';

const markdown = renderSkillMarkdown();

test('skill output has deterministic frontmatter, CLI, MCP and references', () => {
	assert.equal(markdown, renderSkillMarkdown());
	assert.ok(markdown.startsWith('---\nname: codex\ndescription: '));
	for (const expected of [
		'MCP:',
		'ghostpaw-codex call <tool>',
		'Read-only.',
		'| view | string | yes | ',
		...codexSkills.map((guide) => `ghostpaw-codex skill ${guide.name}\`: ${guide.description}`),
		...codexSoulTraits.map((trait) => `- ${trait.principle}`),
	])
		assert.ok(markdown.includes(expected), expected);
});

test('skill metadata satisfies the Agent Skills limits', () => {
	const field = (name: string) => new RegExp(`^${name}: (.*)$`, 'm').exec(markdown)?.[1] ?? '';
	const name = field('name');
	assert.match(name, /^[a-z0-9]+(-[a-z0-9]+)*$/);
	assert.ok(name.length <= 64);
	const description: string = JSON.parse(field('description'));
	assert.ok(description.length > 0 && description.length <= 1024);
	assert.match(description, /Use when/);
});

test('workflow commands do not point at reference files', () => {
	assert.ok(!markdown.includes('references/'));
});

test('tool parameter tables name array element types and document every parameter', () => {
	assert.match(markdown, /\| beliefIds \| array of integer \| no \|/);
	for (const tool of codexTools) {
		const section = markdown.split(`## ${tool.name} (CLI`)[1]?.split('\n## ')[0] ?? '';
		for (const parameter of Object.keys(tool.inputSchema.properties ?? {}))
			assert.ok(section.includes(`| ${parameter} | `), `${tool.name}.${parameter}`);
	}
});
