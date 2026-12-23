// Fuzzes the native platform primitives against this Node. Usage: node primitives.mjs <probe>
import { spawnSync } from 'node:child_process';

const probe = process.argv[2];
let state = Number(process.argv[3] ?? 7);
const random = () => {
	state = (Math.imul(state ^ (state >>> 15), 0x2c1b3c6d) + 0x9e3779b9) >>> 0;
	return ((state ^ (state >>> 13)) >>> 0) / 4294967296;
};
const pick = (list) => list[Math.floor(random() * list.length)];
const hex = (text) => Buffer.from(text, 'utf8').toString('hex');
const bits = (number) => {
	const view = new DataView(new ArrayBuffer(8));
	view.setFloat64(0, number);
	return view.getBigUint64(0).toString(16).padStart(16, '0');
};
const suites = {};
const times = (count, make) => Array.from({ length: count }, make);

const tokens = [
	'{',
	'}',
	'[',
	']',
	',',
	':',
	'"a"',
	'"b"',
	'"',
	'1',
	'-',
	'0',
	'01',
	'1.5',
	'1e3',
	'1.',
	'2e',
	'true',
	'tru',
	'false',
	'null',
	'nul',
	' ',
	'\n',
	'\r\n',
	'\t',
	'"\\n"',
	'"\\u00e9"',
	'"\\ud83d\\ude00"',
	'"\\ud800"',
	'"\\x"',
	'"\\u12"',
	'é',
	'😀',
	'"10"',
	'"2"',
	'\u0001',
	'"\u0001"',
	'x',
	"'",
	'/',
	'1e400',
	'-0',
	'123456789012345678901',
	'"\\"',
	'\\',
	'undefined',
	'NaN',
];
const valid = (depth = 0) => {
	const kind = random();
	if (depth > 3 || kind < 0.4)
		return pick([1, -2.5, 'text', 'é"\\', null, true, 1e21, 1e-7, '', 0.1, '\u007f\u2028']);
	if (kind < 0.7) return times(Math.floor(random() * 4), () => valid(depth + 1));
	return Object.fromEntries(
		times(Math.floor(random() * 4), () => [
			pick(['a', 'b', '10', '2', 'é', '01', '__x']),
			valid(depth + 1),
		]),
	);
};
const mutate = (text) => {
	const at = Math.floor(random() * (text.length + 1));
	return pick([
		text,
		text.slice(0, at),
		text.slice(0, at) + pick(tokens) + text.slice(at),
		text.slice(0, at) + text.slice(at + 1),
	]).toWellFormed();
};
suites.parse = times(60000, () =>
	random() < 0.5
		? times(Math.floor(random() * 9), () => pick(tokens)).join('')
		: mutate(JSON.stringify(valid(), null, pick([0, 1]))),
)
	.concat(['', 'undefined', 'NaN', 'Infinity', '[object Object]'])
	.map((text) => [
		['parse', hex(text)],
		() => {
			try {
				const value = JSON.parse(text);
				return JSON.stringify(value) + JSON.stringify(value, null, 2) + String(value);
			} catch (error) {
				return error.message;
			}
		},
	]);

const alphabet = [
	...'aZz09 .:-_"\'éÉßẞİıKÅΣσςΑΔ',
	' ',
	'\u00a0',
	'\u3000',
	'\ufeff',
	'\u200b',
	'\u2028',
	'\n',
	'\t',
	'\u0301',
	'😀',
	'𐐀',
	'ﬁ',
	'Ǆ',
	'ᾈ',
	'Ⅷ',
	'Ⓐ',
	'中',
	'0x1F',
	'1e5',
	'1.50',
	'+',
	'Infinity',
	'\u00ad',
];
suites.text = times(30000, () =>
	times(Math.floor(random() * 8), () =>
		random() < 0.8 ? pick(alphabet) : String.fromCodePoint(Math.floor(random() * 0xd7ff)),
	).join(''),
)
	.concat(times(5000, (_, code) => String.fromCodePoint(code + 32)))
	.map((text) => [
		['text', hex(text)],
		() =>
			JSON.stringify([
				text.toLowerCase(),
				text
					.toLowerCase()
					.replace(/[^a-z0-9]+/g, ' ')
					.trim(),
				text.trim(),
				text.trimStart(),
				text.replace(/\s+/g, ' ').trim(),
				text.replace(/\s+/g, ' '),
				text.slice(0, 5),
				String(text.trim() === ''),
				String(Number(text)),
				String(text.length),
			]),
	]);

const number = () =>
	pick([
		random(),
		random() * 1e6,
		Math.round(random() * 1e6) / 1000,
		Math.floor(random() * 8000) / 8,
		random() * 10 ** Math.floor(random() * 600 - 300),
		Math.floor(random() * 2 ** 53),
		5e-324,
		1e21,
		1e-7,
		123456789012345680000,
		0.000001,
		-random() * 10,
		1.7976931348623157e308,
		2 ** Math.floor(random() * 1000 - 500),
		0.005,
		1.005,
		0.125,
		-0.001,
	]);
suites.number = times(80000, number).map((value) => [
	['number', bits(value)],
	() => `${value} ${Math.abs(value) < 1e15 ? value.toFixed(2) : '-'} ${Math.round(value)}`,
]);
suites.math = times(80000, () => [
	-random() * pick([0.01, 1, 5, 50, 700]),
	1 + random() * pick([0.001, 1, 10, 1e4]),
]).map(([a, b]) => [
	['math', bits(a), bits(b)],
	() =>
		`${BigInt(`0x${bits(Math.exp(a))}`).toString(16)} ${BigInt(`0x${bits(Math.log(b))}`).toString(16)}`,
]);

const names = [...'abcXYZäÄéèêñçßøåæœđłţžабвЯЖαβγΩ0129 -_.,;!?()#&/+=@', 'ss', 'ae', '€', '“'];
suites.collate = times(60000, () =>
	[0, 0].map(() => times(1 + Math.floor(random() * 4), () => pick(names)).join('')),
).map(([a, b]) => [['collate', hex(a), hex(b)], () => String(Math.sign(a.localeCompare(b)))]);

const zones = Intl.supportedValuesOf('timeZone').concat(
	'UTC',
	'Etc/GMT+5',
	'EST5EDT',
	'Cuba',
	// Not Etc/GMT: Intl calls it UTC when it is asked for, but GMT as the zone of the process.
);
const only = process.argv[4];
let failures = 0;
function check(name, cases, env = {}) {
	const result = spawnSync(probe, {
		input: `${cases.map(([request]) => request.join(' ')).join('\n')}\n`,
		encoding: 'utf8',
		maxBuffer: 1 << 30,
		env: { ...process.env, ...env },
	});
	const answers = result.stdout.trimEnd().split('\n');
	let wrong = 0;
	cases.forEach(([request, expected], index) => {
		const want = expected();
		const got = Buffer.from(answers[index] ?? '', 'hex').toString('utf8');
		if (got === want.toWellFormed()) return;
		if (++wrong <= 8)
			console.log(
				`✗ ${name} ${request
					.slice(1)
					.map((part) =>
						name === 'parse' || name === 'text' || name === 'collate'
							? JSON.stringify(Buffer.from(part, 'hex').toString())
							: part,
					)
					.join(' ')}\n  native: ${got}\n  node:   ${want}`,
			);
	});
	failures += wrong;
	return wrong;
}
for (const [name, cases] of Object.entries(suites))
	if (!only || only === name)
		console.log(`${name}: ${cases.length} cases, ${check(name, cases)} wrong`);
if (!only || only === 'zone') {
	let count = 0;
	let wrong = 0;
	for (const zone of zones) {
		process.env.TZ = zone;
		const cases = times(40, () => Math.floor(1.0e12 + random() * 1.2e12)).map((time) => [
			['zone', bits(time)],
			() => {
				const d = new Date(time);
				const pad = (n) => String(n).padStart(2, '0');
				const name = new Intl.DateTimeFormat('en-US', { timeZoneName: 'short', timeZone: zone })
					.formatToParts(d)
					.find((part) => part.type === 'timeZoneName').value;
				const end = new Date(d.getFullYear(), d.getMonth(), d.getDate(), 23, 59, 59).getTime();
				return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())} ${pad(d.getHours())}:${pad(d.getMinutes())} ${name} ${end} ${new Date(d.getFullYear(), d.getMonth(), d.getDate() + 40, 2, 30, 0).getTime()}`;
			},
		]);
		count += cases.length;
		const bad = check(`zone ${zone}`, cases.slice(0, 40), { TZ: zone });
		wrong += bad;
	}
	console.log(`zone: ${count} cases, ${wrong} wrong`);
}
process.exitCode = failures ? 1 : 0;
