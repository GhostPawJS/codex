// Fails where core/ or js/ use a function of OCaml's standard library that calls itself once per
// element in JavaScript, where long lists overflow the stack. core/slice.ml has a safe concat_map.
import { readdirSync, readFileSync } from 'node:fs';

const unsafe =
	/\bList\.(concat_map|concat|flatten|fold_right2?|split|combine|remove_ass(?:oc|q))\b/;
const found = ['core', 'js'].flatMap((folder) =>
	readdirSync(folder)
		.filter((name) => name.endsWith('.ml'))
		.flatMap((name) =>
			readFileSync(`${folder}/${name}`, 'utf8')
				.split('\n')
				.map((line, index) => ({
					at: `${folder}/${name}:${index + 1}`,
					use: unsafe.exec(line)?.[0],
				}))
				.filter(({ at, use }) => use && !at.startsWith('core/slice.ml')),
		),
);
for (const { at, use } of found) console.error(`${at}: ${use} overflows the stack on long lists`);
process.exitCode = found.length > 0 ? 1 : 0;
