platform ""
	requires {
		build : Build
	}
	exposes []
	packages {
		# The plugin API (`BoinkPlugin`); `Build.roc` and each plugin package name it too.
		plugin: "../../packages/plugin/main.roc",
		roc: "nightly-2026-12-28-23ebd0a",
	}
	provides {
		"roc_plugin_main": main_for_host!,
	}
	hosted {
		"roc_read_bytes": Host.read_bytes!,
		"roc_read_line": Host.read_line!,
		"roc_write_bytes": Host.write_bytes!,
		"roc_write_line": Host.write_line!,
	}
	targets: {
		inputs_dir: "targets/",
		# The host (`libhost.a`, `zig build plugin-host`): Zig's start code and no C library
		# (only libSystem on macOS), so the runner is one executable (a static PIE on Linux). boink names the target of
		# its system with `--target=` (zig/boink/src/roc_target.zig).
		x64musl: {
			inputs: ["libhost.a", app],
			output: Exe,
		},
		arm64musl: {
			inputs: ["libhost.a", app],
			output: Exe,
		},
		# macOS: roc links with its own lld and libSystem.tbd (no SDK); arm64mac gets roc's
		# ad-hoc signature.
		x64mac: {
			inputs: ["libhost.a", app],
			output: Exe,
		},
		arm64mac: {
			inputs: ["libhost.a", app],
			output: Exe,
		},
		# x64win links with lld-link /nodefaultlib: the import library of kernel32.dll, the
		# one DLL that the host calls, comes after the app.
		x64win: {
			inputs: ["libhost.a", app, "kernel32.lib"],
			output: Exe,
		},
	}

import plugin.BoinkPlugin exposing [Batch, Diag, Emitted, Env, Input, Op, Opt, Output, Started, Tool, Use]
import plugin.Build
import plugin.MacBundle
import plugin.Npm
import plugin.Server
import plugin.Web
import Host

# The boink plugin platform (PL1): an app's `Build.roc` is `app [build]` on it, and boink
# builds it into the runner. The runner answers boink's requests, one JSON object per line
# (zig/boink/src/plugin.zig), until `finish` or the end of the input. A line with `blobs`, a list
# of lengths, has that many raw bytes after it. Every hook is pure. The host only moves the
# lines and the bytes. A crash in a hook ends the runner with a `crash` reply (the
# host's `roc_crashed`).

## The `op` of every request.
Request : { op : Str }

ConfigureRequest : { boink : Str, schema : Str, host : Str, dev : Bool }

TransformRequest : { plugin : Str, file : Str, text : Str, deps : List({ path : Str, text : Str }) }

LoadRequest : { plugin : Str, name : Str }

UpdateRequest : { plugin : Str, paths : List(Str) }

## `needs` and `emit`: the paths of the files of a batch. The blobs are their bytes, and for `emit`
## then the output of each run of a tool.
BatchRequest : { plugin : Str, name : Str, files : List(Str), blobs : List(U64) }

JoinRequest : { plugin : Str, facts : List({ name : Str, facts : Str }) }

## The requests that not every version of this platform knows. The reply to `configure` lists
## them, and boink sends no such request that is not in the list.
ops : List(Str)
ops = ["npm", "server", "apps", "macos"]

## A plugin as the reply to `configure` lists it. An `Exe` entry also has its file, its
## pinned `sha256` and its options as a JSON object (text); boink runs it itself.
Info : {
	name : Str,
	version : Str,
	kind : Str,
	claims : List(Str),
	virtual : List(Str),
	folders : List(Str),
	sources : { folders : List(Str), extensions : List(Str), split : Str },
	tools : List(Tool),
	hooks : { needs : Bool, emit : Bool, join : Bool },
	path : Str,
	sha256 : Str,
	options : Str,
}

## The `Info` of an entry that is not a Roc plugin.
other_info : Info
other_info = {
	name: "",
	version: "",
	kind: "",
	claims: [],
	virtual: [],
	folders: [],
	sources: { folders: [], extensions: [], split: "" },
	tools: [],
	hooks: { needs: Bool.False, emit: Bool.False, join: Bool.False },
	path: "",
	sha256: "",
	options: "",
}

## A reply with bytes: its line, and the blobs that follow it.
WithBytes : { line : Str, blobs : List(List(U8)) }

main_for_host! : U32 => I32
main_for_host! = |_version| {
	none : List(Started)
	none = []
	var $started = none
	var $done = Bool.False
	while !$done {
		line = Host.read_line!({})
		if line == "" {
			$done = Bool.True
		} else {
			req : Try(Request, _)
			req = Encoding.Json.parse(line)
			match req {
				Ok({ op: "configure" }) => {
					(cfg, started) = configure(line)
					$started = started
					Host.write_line!(cfg)
				}
				Ok({ op: "transform" }) => Host.write_line!(transform($started, line))
				Ok({ op: "load" }) => Host.write_line!(load($started, line))
				Ok({ op: "update" }) => Host.write_line!(update($started, line))
				Ok({ op: "needs" }) => write!(needs!($started, line))
				Ok({ op: "emit" }) => write!(emit!($started, line))
				Ok({ op: "join" }) => write!(join($started, line))
				Ok({ op: "web" }) => Host.write_line!(web_reply(build.web))
				Ok({ op: "npm" }) => Host.write_line!(npm_reply(build.npm))
				Ok({ op: "server" }) => Host.write_line!(server_reply(build.server))
				Ok({ op: "apps" }) => Host.write_line!(apps_reply(build.apps))
				Ok({ op: "macos" }) => Host.write_line!(macos_reply(build.macos))
				Ok({ op: "finish" }) => {
					Host.write_line!(Encoding.Json.to_str({ ok: Bool.True }))
					$done = Bool.True
				}
				Ok({ op }) => Host.write_line!(failed("The plugin runner has no request `${op}`."))
				Err(_) => Host.write_line!(failed("The plugin runner cannot read the request: it is not a JSON object with an `op`."))
			}
		}
	}
	0
}

write! : WithBytes => {}
write! = |out| {
	Host.write_line!(out.line)
	for blob in out.blobs {
		Host.write_bytes!(blob)
	}
}

failed : Str -> Str
failed = |text| Encoding.Json.to_str({ ok: Bool.False, error: text })

## The reply line of `web`: what the app's `Build.roc` says a web build writes (`Web`).
web_reply : Web -> Str
web_reply = |w| {
	p = w.parts()
	Encoding.Json.to_str({ ok: Bool.True, shape: p.shape, path: p.path, base: p.base, urls: p.urls, exports: p.exports, origin: p.origin })
}

expect web_reply(Web.site("dist").base("/docs")) == "{\"base\":\"/docs\",\"exports\":false,\"ok\":true,\"origin\":\"\",\"path\":\"dist\",\"shape\":\"site\",\"urls\":\"path\"}"

## The reply line of `npm`: the program and the packages of the app's `Build.roc` (`Npm`).
npm_reply : Npm -> Str
npm_reply = |n| {
	p = n.parts()
	Encoding.Json.to_str({ ok: Bool.True, tool: p.tool, list: p.list })
}

expect npm_reply(Pnpm([{ name: "uplot", version: "1.6.32" }])) == "{\"list\":[{\"name\":\"uplot\",\"version\":\"1.6.32\"}],\"ok\":true,\"tool\":\"pnpm\"}"
expect npm_reply(None) == "{\"list\":[],\"ok\":true,\"tool\":\"\"}"

## The reply line of `server`: the server program of the app's `Build.roc` (`Server`).
server_reply : Server -> Str
server_reply = |s| {
	p = s.parts()
	Encoding.Json.to_str({ ok: Bool.True, file: p.file, all: p.all, paths: p.paths, env: p.env, output: p.output })
}

expect server_reply(Server.roc("s.roc").env([("A", "1")])) == "{\"all\":true,\"env\":[{\"name\":\"A\",\"value\":\"1\"}],\"file\":\"s.roc\",\"ok\":true,\"output\":\"build/server\",\"paths\":[]}"
expect server_reply(Server.none) == "{\"all\":true,\"env\":[],\"file\":\"\",\"ok\":true,\"output\":\"\",\"paths\":[]}"

## The reply line of `apps`: the app files of a project (`apps` of `Build`).
apps_reply : List(Str) -> Str
apps_reply = |apps| Encoding.Json.to_str({ ok: Bool.True, apps })

expect apps_reply(["a/app.roc"]) == "{\"apps\":[\"a/app.roc\"],\"ok\":true}"

## The reply line of `macos`: the `.app` data of the app's `Build.roc` (`MacBundle`).
macos_reply : MacBundle -> Str
macos_reply = |m| {
	p = m.parts()
	Encoding.Json.to_str({ ok: Bool.True, texts: p.texts, documents: p.documents, plain_http: p.plain_http, dock_icon: p.dock_icon, sandboxed: p.sandboxed, entitlements: p.entitlements })
}

expect macos_reply(MacBundle.none.name("A")) == "{\"dock_icon\":true,\"documents\":[],\"entitlements\":[],\"ok\":true,\"plain_http\":[],\"sandboxed\":false,\"texts\":[{\"key\":\"name\",\"value\":\"A\"}]}"

## `configure` of every plugin of the list, in order: the reply, and the started plugins.
## The first plugin whose `configure` fails stops it.
configure : Str -> (Str, List(Started))
configure = |line| {
	none : List(Started)
	none = []
	parsed : Try(ConfigureRequest, _)
	parsed = Encoding.Json.parse(line)
	match parsed {
		Err(_) => (failed("The plugin runner cannot read the `configure` request."), none)
		Ok(req) => {
			env : Env
			env = { boink: req.boink, schema: req.schema, host: req.host, dev: req.dev }
			infos : List(Info)
			infos = []
			var $infos = infos
			var $started = none
			var $error = ""
			for u in build.plugins {
				if $error == "" {
					match u {
						Roc({ name, start }) =>
							match start(env) {
								Ok(s) => {
									$started = $started.append(s)
									$infos = $infos.append({
										name: s.name,
										version: s.version,
										kind: "roc",
										claims: s.config.claims,
										virtual: s.config.virtual,
										folders: s.config.?folders ?? [],
										sources: match s.config.?sources {
											Ok(x) => { folders: x.folders, extensions: x.extensions, split: split_text(x.split) }
											Err(_) => other_info.sources
										},
										tools: s.config.?tools ?? [],
										hooks: s.hooks,
										path: "",
										sha256: "",
										options: "",
									})
								}
								Err(text) => {
									$error = Encoding.Json.to_str({ ok: Bool.False, plugin: name, error: text })
								}
							}
						Builtin({ name, options }) => {
							$infos = $infos.append({ ..other_info, name, kind: "builtin", options: options_text(options) })
						}
						Exe({ name, path, sha256, options }) => {
							$infos = $infos.append({ ..other_info, name, kind: "exe", path, sha256, options: options_text(options) })
						}
					}
				}
			}
			if $error == "" {
				(Encoding.Json.to_str({ ok: Bool.True, plugins: $infos, ops }), $started)
			} else {
				($error, none)
			}
		}
	}
}

split_text : [Whole, Folders, Files] -> Str
split_text = |split|
	match split {
		Whole => "whole"
		Folders => "folders"
		Files => "files"
	}

## The options of a built-in or an `Exe` entry as one JSON object (text), for its `configure`.
options_text : List(Opt) -> Str
options_text = |opts| {
	fields = opts.map(
		|o|
			match o {
				Str(k, v) => "${Encoding.Json.to_str(k)}:${Encoding.Json.to_str(v)}"
				Num(k, n) => "${Encoding.Json.to_str(k)}:${n.to_str()}"
				Bool(k, b) => "${Encoding.Json.to_str(k)}:${if (b) "true" else "false"}"
			},
	)
	"{${Str.join_with(fields, ",")}}"
}

expect options_text([Str("set", "a\"b"), Num("n", -3), Bool("on", Bool.True)]) == "{\"set\":\"a\\\"b\",\"n\":-3,\"on\":true}"
expect options_text([]) == "{}"

## `transform` of the plugin the request names.
transform : List(Started), Str -> Str
transform = |started, line| {
	parsed : Try(TransformRequest, _)
	parsed = Encoding.Json.parse(line)
	match parsed {
		Err(_) => failed("The plugin runner cannot read the `transform` request.")
		Ok(req) =>
			match started.find_first(|s| s.name == req.plugin) {
				Err(_) => failed("The plugin runner has no started plugin `${req.plugin}`.")
				Ok(s) => {
					input : Input
					input = { file: req.file, text: req.text, deps: req.deps }
					reply(req.file, (s.transform)(input))
				}
			}
	}
}

## `load` of a virtual module of the plugin the request names.
load : List(Started), Str -> Str
load = |started, line| {
	parsed : Try(LoadRequest, _)
	parsed = Encoding.Json.parse(line)
	match parsed {
		Err(_) => failed("The plugin runner cannot read the `load` request.")
		Ok(req) =>
			match started.find_first(|s| s.name == req.plugin) {
				Err(_) => failed("The plugin runner has no started plugin `${req.plugin}`.")
				Ok(s) => reply(req.name, (s.load)(req.name))
			}
	}
}

## `update` of the plugin the request names: the modules to make again for the changed paths.
update : List(Started), Str -> Str
update = |started, line| {
	parsed : Try(UpdateRequest, _)
	parsed = Encoding.Json.parse(line)
	match parsed {
		Err(_) => failed("The plugin runner cannot read the `update` request.")
		Ok(req) =>
			match started.find_first(|s| s.name == req.plugin) {
				Err(_) => failed("The plugin runner has no started plugin `${req.plugin}`.")
				Ok(s) => updated((s.update)(req.paths))
			}
	}
}

## The reply line of an `update`.
updated : List(Str) -> Str
updated = |modules| Encoding.Json.to_str({ ok: Bool.True, modules })

expect updated(["Routes"]) == "{\"modules\":[\"Routes\"],\"ok\":true}"

## The next blobs of the request, by their lengths.
read_blobs! : List(U64) => List(List(U8))
read_blobs! = |lengths| {
	var $blobs = List.with_capacity(lengths.len())
	for n in lengths {
		$blobs = $blobs.append(Host.read_bytes!(n))
	}
	$blobs
}

without_bytes : Str -> WithBytes
without_bytes = |line| { line, blobs: [] }

## The plugin and the batch of a `needs` or an `emit`, and the blobs after those of the files.
batch! : List(Started), Str => Try((Started, Batch, List(List(U8))), Str)
batch! = |started, line| {
	parsed : Try(BatchRequest, _)
	parsed = Encoding.Json.parse(line)
	match parsed {
		Err(_) => Err("The plugin runner cannot read the request of a batch.")
		Ok(req) => {
			blobs = read_blobs!(req.blobs)
			files = List.map2(req.files, blobs, |path, bytes| { path, bytes })
			match started.find_first(|s| s.name == req.plugin) {
				Err(_) => Err("The plugin runner has no started plugin `${req.plugin}`.")
				Ok(s) => Ok((s, { name: req.name, files }, blobs.drop_first(files.len())))
			}
		}
	}
}

needs! : List(Started), Str => WithBytes
needs! = |started, line|
	match batch!(started, line) {
		Err(text) => without_bytes(failed(text))
		Ok((s, batch, _)) => needed((s.needs)(batch))
	}

emit! : List(Started), Str => WithBytes
emit! = |started, line|
	match batch!(started, line) {
		Err(text) => without_bytes(failed(text))
		Ok((s, batch, results)) => emitted((s.emit)(batch, results))
	}

join : List(Started), Str -> WithBytes
join = |started, line| {
	parsed : Try(JoinRequest, _)
	parsed = Encoding.Json.parse(line)
	match parsed {
		Err(_) => without_bytes(failed("The plugin runner cannot read the `join` request."))
		Ok(req) =>
			match started.find_first(|s| s.name == req.plugin) {
				Err(_) => without_bytes(failed("The plugin runner has no started plugin `${req.plugin}`."))
				Ok(s) => emitted((s.join)(req.facts))
			}
	}
}

## The reply to `needs`: the blobs are the inputs of the runs.
needed : Try(List(Op), List(Diag)) -> WithBytes
needed = |got|
	match got {
		Ok(runs) => {
			line: Encoding.Json.to_str({ ok: Bool.True, ops: runs.map(|o| { tool: o.tool, args: o.args }), blobs: runs.map(|o| o.input.len()) }),
			blobs: runs.map(|o| o.input),
		}
		Err(diags) => without_bytes(refused(diags))
	}

expect {
	got = needed(Ok([{ tool: "bc7", args: ["-q"], input: [1, 2] }]))
	got.line == "{\"blobs\":[2],\"ok\":true,\"ops\":[{\"args\":[\"-q\"],\"tool\":\"bc7\"}]}" and got.blobs == [[1, 2]]
}

## The reply to `emit` and `join`: the blobs are the bytes of the files, then those of the values.
emitted : Try(Emitted, List(Diag)) -> WithBytes
emitted = |got|
	match got {
		Ok(out) => {
			line: Encoding.Json.to_str({
				ok: Bool.True,
				files: out.files.map(|f| f.path),
				modules: out.modules,
				values: (out.?values ?? []).map(|v| { module: v.module, name: v.name, file: v.file, schema: v.schema, key: v.key, taken: v.?taken ?? "" }),
				facts: out.?facts ?? "",
				diags: diag_infos(out.?diags ?? []),
				blobs: blobs_of(out).map(|b| b.len()),
			}),
			blobs: blobs_of(out),
		}
		Err(diags) => without_bytes(refused(diags))
	}

blobs_of : Emitted -> List(List(U8))
blobs_of = |out| out.files.map(|f| f.bytes).concat((out.?values ?? []).map(|v| v.bytes))

expect {
	value = { module: "A", name: "rows", file: "A.rows", schema: 18446744073709551615, bytes: [8, 9], key: "k", taken: "a: A.rows" }
	got = emitted(Ok({ files: [{ path: "a.bin", bytes: [7] }], modules: [{ name: "A", text: "x" }], values: [value] }))
	info = "{\"file\":\"A.rows\",\"key\":\"k\",\"module\":\"A\",\"name\":\"rows\",\"schema\":18446744073709551615,\"taken\":\"a: A.rows\"}"
	got.line == "{\"blobs\":[1,2],\"diags\":[],\"facts\":\"\",\"files\":[\"a.bin\"],\"modules\":[{\"name\":\"A\",\"text\":\"x\"}],\"ok\":true,\"values\":[${info}]}" and got.blobs == [[7], [8, 9]]
}

expect emitted(Ok({ files: [], modules: [{ name: "A", text: "x" }] })).blobs.is_empty()

## The reply of a hook that gave `Err`.
refused : List(Diag) -> Str
refused = |diags| Encoding.Json.to_str({ ok: Bool.False, diags: diag_infos(diags) })

## The messages with each field, for JSON.
diag_infos : List(Diag) -> List({ line : U32, col : U32, title : Str, text : Str, severity : Str, file : Str })
diag_infos = |diags|
	diags.map(
		|d| {
			line: d.line,
			col: d.col,
			title: d.title,
			text: d.text,
			severity: match d.?severity {
				Ok(Warning) => "warning"
				_ => "error"
			},
			file: d.?file ?? "",
		},
	)

# No quick file has the name "".
data_info = |data| {
	name: data.name,
	file: data.file,
	program: data.program,
	key: data.key,
	quick: data.?quick ?? { file: "", text: "", key: "" },
	items: items_info(data.?items ?? { program: "", spans_word: "", line_name: "", pieces: [] }),
	names: data.?names ?? "",
}

items_info = |items| {
	program: items.program,
	spans_word: items.spans_word,
	line_name: items.line_name,
	pieces: items.pieces.map(
		|p| {
			kind: match p.kind {
				Always => "always"
				Part => "part"
				Item => "item"
			},
			text: p.text,
			needs: p.needs,
			line: p.line,
			end: p.end,
		},
	),
}

## The reply line of a `transform` (or `load`): the output with its map as text, or the
## plugin's messages.
reply : Str, Try(Output, List(Diag)) -> Str
reply = |file, got|
	match got {
		Ok(out) => {
			kind = match out.kind {
				Boink => "boink"
				Roc => "roc"
			}
			lines = out.runs.fold(
				"# source ${file}\n",
				|acc, r| "${acc}${r.out_line.to_str()} ${r.out_col.to_str()} ${r.src_line.to_str()} ${r.src_col.to_str()} ${r.len.to_str()}\n",
			)
			runs = out.anchors.fold(
				lines,
				|acc, x| "${acc}a ${x.out_line.to_str()} ${x.out_col.to_str()} ${x.src_line.to_str()} ${x.src_col.to_str()}\n",
			)
			Encoding.Json.to_str({ ok: Bool.True, kind, text: out.text, runs, deps: out.deps, diags: diag_infos(out.?diags ?? []), data: data_info(out.?data ?? { name: "", file: "", program: "", key: "" }) })
		}
		Err(diags) => refused(diags)
	}

expect reply("P.up", Ok({ kind: Boink, text: "<p>A</p>", runs: [{ out_line: 1, out_col: 4, src_line: 1, src_col: 1, len: 1 }], anchors: [{ out_line: 1, out_col: 1, src_line: 1, src_col: 1 }], deps: ["a.txt"] })) == "{\"data\":{\"file\":\"\",\"items\":{\"line_name\":\"\",\"pieces\":[],\"program\":\"\",\"spans_word\":\"\"},\"key\":\"\",\"name\":\"\",\"names\":\"\",\"program\":\"\",\"quick\":{\"file\":\"\",\"key\":\"\",\"text\":\"\"}},\"deps\":[\"a.txt\"],\"diags\":[],\"kind\":\"boink\",\"ok\":true,\"runs\":\"# source P.up\\n1 4 1 1 1\\na 1 1 1 1\\n\",\"text\":\"<p>A</p>\"}"
expect reply("P.up", Err([{ line: 2, col: 3, title: "EMPTY", text: "x" }])) == "{\"diags\":[{\"col\":3,\"file\":\"\",\"line\":2,\"severity\":\"error\",\"text\":\"x\",\"title\":\"EMPTY\"}],\"ok\":false}"
expect refused([{ line: 1, col: 1, title: "T", text: "x", severity: Warning, file: "a/b.txt" }]) == "{\"diags\":[{\"col\":1,\"file\":\"a/b.txt\",\"line\":1,\"severity\":\"warning\",\"text\":\"x\",\"title\":\"T\"}],\"ok\":false}"
