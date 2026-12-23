import { CodexValidationError } from '../errors.ts';

import {
	BELIEF_CATEGORIES,
	BELIEF_SOURCES,
	type BeliefCategory,
	type BeliefSource,
} from './types.ts';

export function assertBeliefClaim(claim: string): void {
	if (claim.trim().length === 0) {
		throw new CodexValidationError('Belief claim must not be empty.');
	}
}

export const validSources = `Valid sources: ${BELIEF_SOURCES.join(', ')}.`;
export const validCategories = `Valid categories: ${BELIEF_CATEGORIES.join(', ')}.`;

function invalid(field: string, value: string, list: string, hint: string) {
	return `${value == null ? `Missing belief ${field}` : `Unsupported belief ${field}: ${value}`}. ${list}${hint}`;
}
function sourceError(source: string) {
	if (!BELIEF_SOURCES.includes(source as BeliefSource))
		return invalid(
			'source',
			source,
			validSources,
			source === 'external' ? ' Try inferred or, if seen first-hand, observed.' : '',
		);
}
function categoryError(category: string) {
	if (!BELIEF_CATEGORIES.includes(category as BeliefCategory))
		return invalid(
			'category',
			category,
			validCategories,
			category === 'prediction' ? ' Try custom.' : '',
		);
}
function check(...errors: (string | undefined)[]) {
	const message = errors.filter(Boolean).join(' ');
	if (message) throw new CodexValidationError(message);
}
export function assertBeliefSource(source: string): asserts source is BeliefSource {
	check(sourceError(source));
}
export function assertBeliefCategory(category: string): asserts category is BeliefCategory {
	check(categoryError(category));
}
export function assertBeliefFields(source: string, category: string) {
	check(sourceError(source), categoryError(category));
}

export function clampCertainty(certainty: number, maxCertainty = 0.99): number {
	if (!Number.isFinite(certainty) || certainty < 0 || certainty > 1) {
		throw new CodexValidationError('Certainty must be a finite number between 0 and 1.');
	}
	return Math.min(maxCertainty, Math.max(0.1, certainty));
}

export function assertBeliefTopic(topic: unknown): void {
	if (topic !== undefined && (typeof topic !== 'string' || topic.trim().length === 0))
		throw new CodexValidationError('Topic must be a non-empty string.');
}
