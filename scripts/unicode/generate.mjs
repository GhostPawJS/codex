// Derives native/unicode_data.ml from this Node's own Unicode tables, so the native build
// lowercases and collates exactly like the npm build. Run with: node scripts/unicode/generate.mjs
import { writeFileSync } from 'node:fs';

const LAST = 0x10ffff;
const isSurrogate = (code) => code >= 0xd800 && code <= 0xdfff;
const codes = (text) => Array.from(text, (char) => char.codePointAt(0));

/** Runs of `[first, last, step, delta]`. */
function lowercaseRuns() {
	const runs = [];
	for (let code = 0x80; code <= LAST; code++) {
		if (isSurrogate(code)) continue;
		const lower = codes(String.fromCodePoint(code).toLowerCase());
		if (lower.length !== 1 || lower[0] === code) continue;
		const delta = lower[0] - code;
		const run = runs.at(-1);
		if (
			run &&
			run[3] === delta &&
			(run[0] === run[1] ? code - run[1] <= 2 : code - run[1] === run[2])
		) {
			run[2] = code - run[1];
			run[1] = code;
		} else runs.push([code, code, 1, delta]);
	}
	return runs.flat();
}

/** Sorted `[first, last]` pairs. */
function ranges(pattern) {
	const found = [];
	for (let code = 0; code <= LAST; code++) {
		if (isSurrogate(code) || !pattern.test(String.fromCodePoint(code))) continue;
		if (found.at(-1)?.[1] === code - 1) found.at(-1)[1] = code;
		else found.push([code, code]);
	}
	return found.flat();
}

/** Code point to collation elements `primary, secondary, tertiary` of the root locale. */
function collation() {
	const blocks = [
		[0x20, 0x7e],
		[0xa0, 0x24f],
		[0x300, 0x36f],
		[0x370, 0x3ff],
		[0x400, 0x52f],
		[0x1e00, 0x1eff],
		[0x2010, 0x2027],
		[0x2030, 0x205e],
		[0x20a0, 0x20bf],
		[0x2190, 0x21ff],
		[0x2200, 0x22ff],
	];
	const collators = ['base', 'accent', 'variant'].map(
		(sensitivity) => new Intl.Collator('en-US', { sensitivity }),
	);
	const [base, accent, full] = collators.map((collator) => collator.compare);
	const assigned = /^\p{Assigned}$/u;
	const all = blocks
		.flatMap(([first, last]) =>
			Array.from({ length: last - first + 1 }, (_, index) => first + index),
		)
		.filter((code) => assigned.test(String.fromCodePoint(code)));
	const atoms = [
		...new Set(all.flatMap((code) => codes(String.fromCodePoint(code).normalize('NFD')))),
	].map((code) => String.fromCodePoint(code));
	const elements = new Map();
	const expansions = new Map();
	const expand = { ß: 'ss', ẞ: 'ss', æ: 'ae', Æ: 'ae', œ: 'oe', Œ: 'oe' };
	const letters = [];
	const marks = [];
	for (const atom of atoms) {
		const wide = expand[atom] ?? atom.normalize('NFKD').toLowerCase();
		if (full(`a${atom}`, 'a') === 0) elements.set(atom, []);
		else if (base(`a${atom}`, 'a') === 0) marks.push(atom);
		else if ([...wide].length > 1 && base(atom, wide) === 0) expansions.set(atom, wide);
		else letters.push(atom);
	}
	marks.sort(full);
	marks.forEach((mark, index) => {
		const rank =
			index > 0 && accent(mark, marks[index - 1]) === 0
				? elements.get(marks[index - 1])[1]
				: 16 * index + 1000;
		elements.set(mark, [0, rank, 0]);
	});
	letters.sort((a, b) => full(a, b) || a.codePointAt(0) - b.codePointAt(0));
	// Letters such as ø are their plain letter plus a secondary weight that sits among the marks.
	const between = (compare) => {
		const below = marks.filter((mark) => compare(mark) <= 0).map((mark) => elements.get(mark)[1]);
		const same = marks.find((mark) => compare(mark) === 0);
		return same ? elements.get(same)[1] : Math.max(1000, ...below) + 1;
	};
	let [primary, tertiary, plain] = [0, 0, ''];
	letters.forEach((letter, index) => {
		const previous = letters[index - 1];
		if (previous === undefined || base(previous, letter) !== 0)
			[primary, tertiary, plain] = [primary + 1, 0, letter];
		else if (accent(previous, letter) !== 0) tertiary = 0;
		else if (full(previous, letter) !== 0) tertiary += 1;
		if (accent(plain, letter) === 0) elements.set(letter, [primary, 0, tertiary]);
		else {
			let rank = between((mark) => accent(plain + mark, letter));
			const before = elements.get(previous);
			if (base(previous, letter) === 0 && accent(previous, letter) !== 0 && before[4] >= rank)
				rank = before[4] + 1;
			elements.set(letter, [primary, 0, tertiary, 0, rank, 0]);
		}
	});
	for (const [atom, wide] of expansions) {
		const lowered = [...wide].flatMap((char) => elements.get(char) ?? []);
		const wanted = lowered.map((value, index) => (index % 3 === 2 ? 5 : value));
		if (atom in expand && accent(atom, wide) !== 0) {
			// A ligature carries a secondary weight between its letters, somewhere among the marks.
			const [first, last] = wide;
			wanted.splice(
				3,
				0,
				0,
				between((mark) => accent(first + mark + last, atom)),
				5,
			);
		}
		elements.set(atom, wanted);
	}
	return all.map((code) => [
		code,
		[...String.fromCodePoint(code).normalize('NFD')].flatMap((atom) => elements.get(atom) ?? []),
	]);
}

const list = (numbers) => {
	const lines = [''];
	for (const number of numbers) {
		const text = `${number < 0 ? `(${number})` : number};`;
		if (lines.at(-1).length + text.length > 96) lines.push('');
		lines[lines.length - 1] += text;
	}
	return `[|\n${lines.map((line) => `  ${line}`).join('\n')}\n|]`;
};
const table = collation();
const packed = table.flatMap(([code, elements]) => [code, elements.length / 3, ...elements]);
writeFileSync(
	new URL('../../native/unicode_data.ml', import.meta.url),
	`(* Generated by scripts/unicode/generate.mjs from Unicode ${process.versions.unicode}. Do not edit. *)

(* first, last, step, delta *)
let lowercase = ${list(lowercaseRuns())}

(* first, last *)
let cased = ${list(ranges(/^\p{Cased}$/u))}

let case_ignorable = ${list(ranges(/^\p{Case_Ignorable}$/u))}

(* code, count, then count times: primary, secondary, tertiary *)
let collation = ${list(packed)}
`,
);
