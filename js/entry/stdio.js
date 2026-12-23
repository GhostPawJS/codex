/** Answers newline-delimited JSON messages in order, honouring the output's backpressure. */
export async function serveMcpStdio(server, options = {}) {
	const input = options.input ?? process.stdin;
	const output = options.output ?? process.stdout;
	const respond = async (line) => {
		if (!line.trim()) return;
		const response = await server.handleLine(line.replace(/\r$/, ''));
		if (response !== undefined)
			await new Promise((resolve, reject) => {
				output.write(`${response}\n`, (error) => (error ? reject(error) : resolve()));
			});
	};
	input.setEncoding('utf8');
	let rest = '';
	for await (const chunk of input) {
		const lines = (rest + chunk).split('\n');
		rest = lines.pop();
		for (const line of lines) await respond(line);
	}
	await respond(rest);
}
