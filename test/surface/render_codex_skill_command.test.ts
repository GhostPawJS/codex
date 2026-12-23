import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { codexSkills, codexTools } from '../support/api.ts';
import { renderCodexSkillCommand, renderSkillMarkdown, validateInput } from '../support/core.ts';

test('CLI guide content is byte-identical to every generated reference', () => {
	for (const guide of codexSkills) {
		assert.equal(
			renderCodexSkillCommand([guide.name]),
			readFileSync(
				new URL(`../../skills/codex/references/${guide.name}.md`, import.meta.url),
				'utf8',
			),
		);
		assert.ok(
			renderCodexSkillCommand(['--list']).includes(`${guide.name}  ${guide.description}\n`),
		);
	}
	assert.match(renderCodexSkillCommand(['--help']), /skill <guide>/);
	assert.throws(
		() => renderCodexSkillCommand(['capture-beliefs-wel']),
		/did you mean capture-beliefs-well\?.*skill --list/,
	);
});

test('every rendered tool example validates and occurs exactly once', () => {
	const markdown = renderSkillMarkdown();
	for (const tool of codexTools) {
		const examples = [
			...markdown.matchAll(
				new RegExp(`Example: \`ghostpaw-codex call ${tool.name} '(.*?)'\``, 'g'),
			),
		];
		assert.equal(examples.length, 1, tool.name);
		assert.deepEqual(
			validateInput(tool.inputSchema, JSON.parse(examples[0]?.[1] ?? 'null')),
			[],
			tool.name,
		);
	}
	assert.ok(!/npx|Node\.js 24/.test(markdown.split('## Without the binary')[0] ?? ''));
});
