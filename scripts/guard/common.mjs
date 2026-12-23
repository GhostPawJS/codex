import { existsSync, readFileSync, writeFileSync } from 'node:fs';

export const budgets = existsSync('budgets.json')
	? JSON.parse(readFileSync('budgets.json', 'utf8'))
	: {};
export const updating = process.argv.includes('--update');
export function update(section, values) {
	budgets[section] = values;
	writeFileSync('budgets.json', `${JSON.stringify(budgets, null, '\t')}\n`);
}
export function gate(rows) {
	console.table(rows);
	if (rows.some((row) => row.status === 'FAIL')) process.exitCode = 1;
}
