(** The process environment of the command line and the MCP server, on Node.js. *)

type build = { variant : string; target : string option }

let build : build =
  let binary : bool =
    [%mel.raw
      {|(() => { try { return process.getBuiltinModule('node:sea').isSea(); } catch { return false; } })()|}]
  in
  let platform : string =
    [%mel.raw {|`${process.platform === 'win32' ? 'windows' : process.platform}-${process.arch}`|}]
  in
  if binary then { variant = "binary"; target = Some platform } else { variant = "npm"; target = None }

let env : string -> string option = [%mel.raw "name => process.env[name]"]
let arguments : unit -> string array = [%mel.raw "() => process.argv.slice(2)"]
let argv () = Array.to_list (arguments ())

(* {1 Streams} *)

let out : string -> unit = [%mel.raw "text => { process.stdout.write(text); }"]
let err : string -> unit = [%mel.raw "text => { process.stderr.write(text); }"]
let stdin_is_tty : unit -> bool = [%mel.raw "() => process.stdin.isTTY === true"]

let read_stdin : unit -> string =
  [%mel.raw
    {|() => {
	const { readSync } = process.getBuiltinModule('node:fs');
	const chunks = [];
	const chunk = Buffer.allocUnsafe(65536);
	for (;;) {
		let size;
		try {
			size = readSync(0, chunk);
		} catch (error) {
			if (error.code === 'EOF') break;
			if (error.code !== 'EAGAIN') throw error;
			Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 5);
			continue;
		}
		if (size === 0) break;
		chunks.push(Buffer.from(chunk.subarray(0, size)));
	}
	return Buffer.concat(chunks).toString('utf8');
}|}]

(* {1 Files} *)

let read_file : string -> string option =
  [%mel.raw
    {|path => {
	try {
		return process.getBuiltinModule('node:fs').readFileSync(path, 'utf8');
	} catch {
		return undefined;
	}
}|}]

let exists : string -> bool = [%mel.raw "path => process.getBuiltinModule('node:fs').existsSync(path)"]

let is_file : string -> bool =
  [%mel.raw
    {|path => {
	try {
		return process.getBuiltinModule('node:fs').statSync(path).isFile();
	} catch {
		return false;
	}
}|}]

let real_path : string -> string = [%mel.raw "path => process.getBuiltinModule('node:fs').realpathSync(path)"]

(** Inode and change time; empty when the file is gone. *)
let fingerprint : string -> string =
  [%mel.raw
    {|path => {
	const info = process.getBuiltinModule('node:fs').statSync(path, { bigint: true, throwIfNoEntry: false });
	return info === undefined ? '' : `${info.ino}:${info.ctimeNs}`;
}|}]

(** Creates missing directories privately; returns the system's error code on failure. *)
let make_directory : string -> string option =
  [%mel.raw
    {|path => {
	try {
		process.getBuiltinModule('node:fs').mkdirSync(path, { recursive: true, mode: 0o700 });
	} catch (error) {
		return error.code;
	}
}|}]

let create_private : string -> unit =
  [%mel.raw
    {|path => {
	const { closeSync, openSync } = process.getBuiltinModule('node:fs');
	try {
		closeSync(openSync(path, 'wx', 0o600));
	} catch (error) {
		if (error.code !== 'EEXIST') throw error;
	}
}|}]

let home : unit -> string = [%mel.raw "() => process.getBuiltinModule('node:os').homedir()"]
let join : string -> string -> string = [%mel.raw "(base, path) => process.getBuiltinModule('node:path').join(base, path)"]
let absolute : string -> string = [%mel.raw "path => process.getBuiltinModule('node:path').resolve(path)"]
let dirname : string -> string = [%mel.raw "path => process.getBuiltinModule('node:path').dirname(path)"]
