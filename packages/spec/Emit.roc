import Scm
import Step
import "specs/every.scm" as every : Str

## The canonical step lines (docs/BOINK_SPECS.md 4): the form the Blitz host
## (Rust) and DVUI (Zig) drivers read with the tokenizer they have today.
## An interchange form, never written by hand.
##
## One item per line, tokens separated by one space:
##
## - words: step names, locator kinds, roles, hosts, keywords such as `dark`,
##   numbers and `true`/`false`;
## - quoted strings for every text, with the escapes `\\`, `\"`, `\n`, `\t`
##   and `\r`;
## - `@n` after a locator whose `:nth` is `n`.
##
## The first line is `test "NAME"`, then one line per setup item, then one
## per step. A step of an `only` block starts with `only HOST...`. Every
## step reads positionally: its name fixes its arguments, a locator is its
## kind and then one value (`role ROLE "NAME"`: two), an optional argument
## is last, and nothing depends on whether a token was quoted. The step
## names are the `.scm` names.
Emit := [].{

	## Every line of a spec, `only` blocks as prefixes.
	lines : Step.Spec -> Str
	lines = |spec| {
		steps = spec.steps.map(
			|p|
				if p.only.is_empty() {
					Emit.step(p.step)
				} else {
					"only ${Str.join_with(p.only.map(Step.host_name), " ")} ${Emit.step(p.step)}"
				},
		)
		Emit.join(spec, steps)
	}

	## The lines one runner reads: the core steps and its `only` steps,
	## without prefixes. A core step the runner cannot run is an error.
	for_host : Step.Spec, Step.Host -> Try(Str, Scm.Problem)
	for_host = |spec, host| {
		placed = Step.for_host(spec, host)?
		Ok(Emit.join(spec, placed.map(|p| Emit.step(p.step))))
	}

	## The one line of a runner that skips a spec whose setup's `(hosts ...)`
	## does not name it (`Step.runs_on`): `skip "NAME" only HOST...`. Not a
	## failure, and it needs no golden: `scripts/spec-verdict.sh` takes it from
	## a runner the line does not name (docs/BOINK_SPECS.md 6.6).
	skip : Step.Spec, Step.Host -> Try(Str, [Runs])
	skip = |spec, host|
		if Step.runs_on(spec, host) {
			Err(Runs)
		} else {
			named = spec.setup.join_map(
				|s|
					match s {
						Hosts(hs) => hs
						_ => []
					},
			)
			Ok("skip ${Emit.quote(spec.name)} only ${Str.join_with(named.map(Step.host_name), " ")}")
		}

	## What the Blitz or DVUI driver gets for a spec (docs/BOINK_SPECS.md
	## 6.2). `Lines`: the lines of `for_host` with only the app of the
	## runner's vocabulary (`Step.app_for`), each step line ending with
	## ` # L:C`, its place in the `.scm`: a comment to the drivers'
	## tokenizers, which their `fail` lines give back. `Verdict`: the runner's
	## verdict lines (3.4) when it runs nothing: the spec does not parse, the
	## runner refuses a step, or the spec has no app of its vocabulary; or the
	## one `skip` line of a spec for other runners (`skip`). The web runner's
	## setup (`page`, `hosts`, `bare`) is not in the lines.
	driver : Str, Step.Host -> [Lines(Str), Verdict(Str)]
	driver = |source, host| Emit.driver_for(source, host, Err(NoApp))

	## `driver`, where a spec with no app of the runner's vocabulary runs the
	## app `default_app` (`boink test`: the app under test) in place of the
	## refusal.
	driver_for : Str, Step.Host, Try(Str, [NoApp]) -> [Lines(Str), Verdict(Str)]
	driver_for = |source, host, default_app| {
		spec = match Step.parse(source) {
			Ok(sp) => sp
			Err(p) => return Verdict("error ${Scm.describe(p)}\n")
		}
		match Emit.skip(spec, host) {
			Ok(line) => return Verdict("${line}\n")
			Err(Runs) => {}
		}
		refused = |p| Verdict("test ${Emit.quote(spec.name)}\nerror ${Scm.describe(p)}\n")
		placed = match Step.for_host(spec, host) {
			Ok(ps) => ps
			Err(p) => return refused(p)
		}
		want = Step.view_of(host)
		run_setup = match (Step.app_for(spec, host), default_app) {
			(Ok(_), _) => Ok(spec.setup)
			(Err(_), Ok(path)) => Ok([App({ path, view: want })].concat(spec.setup))
			(Err(why), Err(NoApp)) => Err(why)
		}
		match run_setup {
			Err(why) => refused({ pos: { line: 1, column: 1 }, message: why })
			Ok(all) => {
				kept = all.keep_if(
					|s|
						match s {
							App({ view, .. }) => view == want
							Page(_) | Hosts(_) | Bare => Bool.False
							_ => Bool.True
						},
				)
				steps = placed.map(|p| "${Emit.step(p.step)} # ${p.pos.line.to_str()}:${p.pos.column.to_str()}")
				Lines(Emit.join({ ..spec, setup: kept }, steps))
			}
		}
	}

	join : Step.Spec, List(Str) -> Str
	join = |spec, steps| {
		head = ["test ${Emit.quote(spec.name)}"].concat(spec.setup.map(Emit.setup))
		"${Str.join_with(head.concat(steps), "\n")}\n"
	}

	## A quoted string token.
	quote : Str -> Str
	quote = |s| {
		escaped = s.replace_each("\\", "\\\\").replace_each("\"", "\\\"").replace_each("\n", "\\n").replace_each("\t", "\\t").replace_each("\r", "\\r")
		"\"${escaped}\""
	}

	## A decimal without a trailing `.0`.
	dec : Dec -> Str
	dec = |d| {
		s = d.to_str()
		if (s.ends_with(".0")) s.drop_suffix(".0") else s
	}

	setup : Step.Setup -> Str
	setup = |s|
		match s {
			App({ path, view }) => "app ${Emit.quote(path)} ${Emit.view_name(view)}"
			Args(a) => "args ${Emit.quote(a)}"
			Seed(n) => "seed ${n.to_str()}"
			InitialLocation(l) => "initial-location ${Emit.quote(l)}"
			File({ name, mime, text }) => "file ${Emit.quote(name)} ${Emit.quote(mime)} ${Emit.quote(text)}"
			Folder({ name, files }) => Str.join_with(["folder ${Emit.quote(name)}"].concat(files.map(|f| "${Emit.quote(f.path)} ${Emit.quote(f.text)}")), " ")
			Storage({ area, key, value }) => "${if (area == Local) "local-storage" else "session-storage"} ${Emit.quote(key)} ${Emit.quote(value)}"
			Page(p) => "page ${Emit.quote(p)}"
			Hosts(hs) => "hosts ${Str.join_with(hs.map(Step.host_name), " ")}"
			Bare => "bare"
		}

	view_name : [Html, Dvui, Macos, Android] -> Str
	view_name = |view|
		match view {
			Html => "html"
			Dvui => "dvui"
			Macos => "macos"
			Android => "android"
		}

	## A locator's tokens, with its `@n`.
	loc : Step.Loc -> Str
	loc = |l| {
		by = match l.by {
			Role({ role, name }) => "role ${role} ${Emit.quote(name)}"
			Label(v) => "label ${Emit.quote(v)}"
			Text(v) => "text ${Emit.quote(v)}"
			TestId(v) => "test-id ${Emit.quote(v)}"
			Css(v) => "css ${Emit.quote(v)}"
		}
		match l.nth {
			Unique => by
			Nth(k) => "${by} @${k.to_str()}"
		}
	}

	## The options of a pointer step, in the order of `Step.ptr_opts`; none for the defaults.
	ptr : Step.Ptr -> List(Str)
	ptr = |o|
		[
			match o.button {
				Auto => []
				Primary => [":button", "primary"]
				Middle => [":button", "middle"]
				Secondary => [":button", "secondary"]
				Back => [":button", "back"]
				Forward => [":button", "forward"]
			},
			if (o.mods.is_empty()) [] else [":mods", Emit.quote(Str.join_with(o.mods, "+"))],
			match o.kind {
				Mouse => []
				Pen => [":kind", "pen"]
				Touch => [":kind", "touch"]
			},
			match o.pressure {
				Auto => []
				Set(p) => [":pressure", Emit.dec(p)]
			},
			if (o.clicks == 0) [] else [":clicks", o.clicks.to_str()],
			if (o.id == 0) [] else [":id", o.id.to_str()],
			if (o.zoom) [":zoom"] else [],
		].join()

	## A step's line, without an `only` prefix.
	step : Step -> Str
	step = |s| {
		n = Step.name(s)
		q = Emit.quote
		args = match s {
			DblClick(l) | Check(l) | Uncheck(l) | Focus(l) | Blur(l) | Submit(l) | ExpectVisible(l) | ExpectAbsent(l) | ExpectFocused(l) => [Emit.loc(l)]
			Click(l, o) | PointerMove(l, o) | PointerDown(l, o) | PointerUp(l, o) | PointerCancel(l, o) | ContextClick(l, o) => [Emit.loc(l)].concat(Emit.ptr(o))
			LongPress(l, ms) => [Emit.loc(l)].concat(if (ms == 500) [] else [":ms", ms.to_str()])
			Fill(l, t) | SelectOption(l, t) | ExpectText(l, t) | ExpectValue(l, t) | MarkNode(l, t) | ExpectSameNode(l, t) | ExpectAnim(l, t) => [Emit.loc(l), q(t)]
			Press({ target, chord, code, composing, altgraph }) => {
				at = match target {
					Focused => "focused"
					At(l) => Emit.loc(l)
				}
				opts = [(code != "", ":code ${q(code)}"), (composing, ":composing"), (altgraph, ":altgraph")].keep_if(|(given, _)| given).map(|(_, o)| o)
				[at, q(Step.chord_text(chord))].concat(opts)
			}
			Navigate(t) | ExpectLocation(t) | ExpectTitle(t) | ExpectHeld(t) | ExpectAllocs(t) | DevError(t) | Screenshot(t) | Mark(t) | ExpectTaskError(t) => [q(t)]
			Back | Forward | CloseWindow | Quit | Reopen | ExpectRunning | ExpectLaw | DevSave | Labels | Dump | AwaitWork | Reload | ExpectHydrated | ExpectAdopted | ExpectNoTaskErrors => []
			Files({ target, names }) | Drop({ target, names }) => [Emit.loc(target)].concat(names.map(q))
			ExpectStorage(k, v) | ExpectSaved(k, v) => [q(k), q(v)]
			ExpectPromise(t) | ExpectLawFail(t) => [q(t)]
			ExpectNoStorage(k) => [q(k)]
			StorageChanged({ key, value: Ok(v) }) => [q(key), q(v)]
			StorageChanged({ key, value: Err(Removed) }) => [q(key)]
			ExpectAttr({ target, name, value }) => [Emit.loc(target), q(name), q(value)]
			ExpectNoAttr({ target, name }) => [Emit.loc(target), q(name)]
			ExpectChecked(l, b) | ExpectDisabled(l, b) => [Emit.loc(l), if (b) "true" else "false"]
			ExpectCount(l, k) => [Emit.loc(l), k.to_str()]
			StubHttp({ label, url, status, body, headers, after, chunks, every: gap }) =>
				[q(label), q(url), status.to_str(), q(body)]
					.concat(headers.join_map(|h| [q(h.name), q(h.value)]))
					.concat(if (after == 0) [] else [":after", after.to_str()])
					.concat(if (gap == 0) [] else [":every", gap.to_str()])
					.concat(if (chunks.is_empty()) [] else [":chunks", chunks.len().to_str()].concat(chunks.map(q)))
			ExpectRequest({ url, method, headers, body, count }) =>
				[":url", q(url), ":method", q(method)]
					.concat(headers.join_map(|h| [":header", q(h.name), q(h.value)]))
					.concat(
						match body {
							Any => []
							Is(b) => [":body", q(b)]
						},
					)
					.concat(if (count == 1) [] else [":count", count.to_str()])
			StubHttpReject({ label, kind, detail }) => [q(label), if (kind == Network) "network" else "timeout", q(detail)]
			RunEffect(k) | ExpectPendingEffects(k) | TickInterval(k) | ExpectCalls(k) | ExpectWrites(k) | ExpectBlocks(k) | ExpectSubs(k) | ExpectLeaving(k) | Advance(k) | Wait(k) => [k.to_str()]
			EmitPort({ port, json }) => [q(port), q(json)]
			AnswerPort({ occurrence, answer }) =>
				[occurrence.to_str()].concat(
					match answer {
						Reply(j) => ["reply", q(j)]
						Throw(m) => ["throw", q(m)]
						TooLarge => ["too-large"]
						Timeout => ["timeout"]
					},
				)
			ExpectPortSent({ port, index, json }) => [q(port), index.to_str(), q(json)]
			AnswerJs({ name, answer }) =>
				[q(name)].concat(
					match answer {
						Reply(j) => ["ok", q(j)]
						Fail(j) => ["fail", q(j)]
						Throw(m) => ["throw", q(m)]
						Hold => ["hold"]
						Handle => ["handle"]
					},
				)
			EmitJs({ name, event }) =>
				[q(name)].concat(
					match event {
						Value(j) => [q(j)]
						End => ["end"]
						Fail(j) => ["fail", q(j)]
					},
				)
			ExpectJsCall({ name, index, json }) => [q(name), index.to_str(), q(json)]
			ExpectJsListening({ name, count }) => [q(name), count.to_str()]
			EmitComponent({ component, name, json }) => [q(component), q(name), q(json)]
			ExpectTasks(ks) => ks.map(q)
			ExpectReact({ name, at_most, skip: skipped }) =>
				[q(name)]
					.concat(if (at_most.is_empty()) [] else [":at-most"].concat(at_most))
					.concat(if (skipped.is_empty()) [] else [":skip"].concat(skipped))
			Until({ ms, check }) => [ms.to_str(), Emit.step(check)]
			Size({ width, height, scale }) => [width.to_str(), height.to_str(), Emit.dec(scale)]
			Scheme(sc) => [if (sc == Dark) "dark" else "light"]
			Motion(m) => [if (m == Reduce) "reduce" else "no-preference"]
			Ime(i) =>
				match i {
					Enable => ["enable"]
					Disable => ["disable"]
					Preedit({ text, cursor }) =>
						match cursor {
							AtEnd => ["preedit", q(text)]
							At(k) => ["preedit", q(text), k.to_str()]
						}
					Commit(t) => ["commit", q(t)]
					ClearCommit(t) => ["clear-commit", q(t)]
				}
			Wheel(l, dy, o) => [Emit.loc(l), dy.to_str()].concat(Emit.ptr(o))
			Slide(l, v) => [Emit.loc(l), Emit.dec(v)]
			Scroll({ target, first, count }) => [Emit.loc(target), first.to_str(), count.to_str()]
			ExpectRange({ target, start, end, len }) => [Emit.loc(target), start.to_str(), end.to_str(), len.to_str()]
			ExpectRows(l, k) => [Emit.loc(l), k.to_str()]
			Frame(k) => [k.to_str()]
			StepSource({ source, count }) => [q(source), count.to_str()]
			ExpectSurfaces({ shown, ticking, time }) => [shown.to_str(), ticking.to_str(), time.to_str()]
			ExpectScene(l, t) => [Emit.loc(l), q(t)]
			Menu(path) | StatusItem(path) => path.map(q)
			ContextMenu(l, path) | MenuButton(l, path) => [Emit.loc(l)].concat(path.map(q))
			ExpectMenuItem({ state, path }) => [state].concat(path.map(q))
			AnswerQuestion(t) => [q(t)]
			ExpectQuit(w) => [w]
			WorkerPool(k) => [k.to_str()]
			ExpectWorkers(ws) => ws.join_map(|w| [q(w.name), w.count.to_str()])
			ExpectViews({ target, min, max }) => [Emit.loc(target), min.to_str(), max.to_str()]
			ExpectAppKit({ counter, min, max }) => [counter, min.to_str(), max.to_str()]
			Drag({ target, from_x, from_y, to_x, to_y }) => [Emit.loc(target), Emit.dec(from_x), Emit.dec(from_y), Emit.dec(to_x), Emit.dec(to_y)]
			ExpectRect({ target, x, y, width, height }) => [Emit.loc(target), Emit.dec(x), Emit.dec(y), Emit.dec(width), Emit.dec(height)]
			Delta({ mark, field, min, max }) => [q(mark), field, min.to_str(), max.to_str()]
			BenchWheel({ target, dy, frames }) => ["wheel", Emit.loc(target), dy.to_str(), frames.to_str()]
			ExpectCss({ target, prop, value }) => [Emit.loc(target), q(prop), q(value)]
			ExpectAnimating(b) => [if (b) "true" else "false"]
			ExpectAnimations({ target, count, subtree }) => [Emit.loc(target), count.to_str()].concat(if (subtree) ["subtree"] else [])
			ExpectKeyframes(k) | ExpectFrames(k) => [k.to_str()]
			ExpectScroll({ x, y }) => [Emit.dec(x), Emit.dec(y)]
			ExpectEntry(l, t) => [Emit.loc(l), q(t)]
			Dispatch({ target, event, data }) => [Emit.loc(target), q(event), q(data)]
			HostAnswer({ name: service, status, text, hold }) =>
				[q(service), q(text)]
					.concat(if (status == 200) [] else [":status", status.to_str()])
					.concat(if (hold) [":hold"] else [])
			HostEvent({ name: event, data }) => [q(event), q(data)]
			ExpectHost(Line(line)) => [q(line)]
			ExpectHost(Nothing) => []
			ExpectStatus({ url, status }) => [q(url), status.to_str()]
			ExpectHeader({ url, name, value }) => [q(url), q(name), q(value)]
			ExpectBodyHas({ url, text }) | ExpectBodyLacks({ url, text }) => [q(url), q(text)]
			Host({ words, nth }) =>
				words.map(q).concat(
					match nth {
						Unique => []
						Nth(k) => ["@${k.to_str()}"]
					},
				)
		}
		Str.join_with([n].concat(args), " ")
	}

	# ------------------------------------------------------------ the reader

	## Read step lines back into a spec. Blank lines and `# ` comments are
	## skipped, as the drivers do.
	read : Str -> Try(Step.Spec, Scm.Problem)
	read = |text| {
		var $name = Err(NoTest)
		var $setup = []
		var $steps = []
		var $line_no = 0.U64
		for raw in text.split_on("\n") {
			$line_no = $line_no + 1
			start = { line: $line_no, column: 1 }
			(toks, nth) = Emit.tokenize(raw, $line_no)?
			match toks {
				[] => {}
				[head, .. as rest] =>
					match $name {
						Err(NoTest) => {
							match (head.text, rest) {
								("test", [n]) => {
									$name = Ok(n.text)
								}
								_ => return Err({ pos: head.pos, message: "the step lines start with test \"NAME\"" })
							}
						}
						Ok(_) =>
							if head.text == "only" {
								(only_hosts, body) = Emit.hosts(rest, head.pos)?
								$steps = $steps.append({ step: Step.line(body, nth, head.pos)?, only: only_hosts, pos: start })
							} else if Step.is_setup_name(head.text) {
								if !$steps.is_empty() {
									return Err({ pos: head.pos, message: "the setup line ${head.text} comes after a step" })
								}
								$setup = $setup.append({ item: Step.setup_line(toks, head.pos)?, pos: start })
							} else {
								$steps = $steps.append({ step: Step.line(toks, nth, head.pos)?, only: [], pos: start })
							}
					}
			}
		}
		test_name = match $name {
			Ok(n) => n
			Err(NoTest) => return Err({ pos: { line: 1, column: 1 }, message: "the step lines start with test \"NAME\"" })
		}
		if $steps.is_empty() {
			return Err({ pos: { line: $line_no, column: 1 }, message: "the test has no steps" })
		}
		Step.finish({ name: test_name, setup: $setup, steps: $steps })
	}

	## The hosts of an `only` prefix and the step after them.
	hosts : List(Step.Tok), Scm.Pos -> Try((List(Step.Host), List(Step.Tok)), Scm.Problem)
	hosts = |toks, pos| {
		var $out = []
		var $i = 0.U64
		while $i < toks.len() {
			match toks.get($i) {
				Ok(tok) =>
					match Step.host_of(tok.text) {
						Ok(h) => {
							if $out.contains(h) {
								return Err({ pos: tok.pos, message: "host ${tok.text} is named twice" })
							}
							$out = $out.append(h)
							$i = $i + 1
						}
						Err(_) => break
					}
				Err(_) => break
			}
		}
		if $out.is_empty() {
			return Err({ pos, message: "only names at least one host: ${Step.host_list}" })
		}
		body = toks.drop_first($i)
		match body.first() {
			Err(_) => Err({ pos, message: "only holds at least one step" })
			Ok(t) if t.text == "only" => Err({ pos: t.pos, message: "only blocks do not nest" })
			Ok(_) => Ok(($out, body))
		}
	}

	## The tokens of a line and its `@n`: words, quoted strings, `@n`; a `#`
	## followed by a space or the line end starts a comment.
	tokenize : Str, U64 -> Try((List(Step.Tok), [Unique, Nth(U64)]), Scm.Problem)
	tokenize = |raw, line_no| {
		bytes = raw.to_utf8()
		var $i = 0.U64
		var $col = 1.U64
		var $toks = []
		var $nth = Unique
		at = |col| { line: line_no, column: col }
		while $i < bytes.len() {
			b = bytes.get($i) ?? 0
			if b == ' ' or b == '\t' or b == '\r' {
				$i = $i + 1
				$col = $col + 1
			} else if b == '#' and ((bytes.get($i + 1) ?? ' ') == ' ' or (bytes.get($i + 1) ?? ' ') == '\t') {
				break
			} else if b == '"' {
				start = $col
				$i = $i + 1
				$col = $col + 1
				var $out = []
				var $closed = Bool.False
				while $i < bytes.len() and !$closed {
					d = bytes.get($i) ?? 0
					if d == '"' {
						$closed = Bool.True
					} else if d == '\\' {
						e = bytes.get($i + 1) ? |_| { pos: at(start), message: "unterminated string" }
						decoded = match e {
							'n' => '\n'
							'r' => '\r'
							't' => '\t'
							'"' => '"'
							'\\' => '\\'
							_ => return Err({ pos: at($col), message: "unsupported string escape" })
						}
						$out = $out.append(decoded)
						$i = $i + 1
						$col = $col + 1
					} else {
						$out = $out.append(d)
					}
					$i = $i + 1
					if d < 0x80 or d >= 0xC0 {
						$col = $col + 1
					}
				}
				if !$closed {
					return Err({ pos: at(start), message: "unterminated string" })
				}
				s = Str.from_utf8($out) ? |_| { pos: at(start), message: "string is not valid UTF-8" }
				$toks = $toks.append({ text: s, pos: at(start) })
			} else {
				start = $col
				from = $i
				while $i < bytes.len() and !((bytes.get($i) ?? ' ') == ' ' or (bytes.get($i) ?? ' ') == '\t' or (bytes.get($i) ?? ' ') == '\r') {
					d = bytes.get($i) ?? 0
					$i = $i + 1
					if d < 0x80 or d >= 0xC0 {
						$col = $col + 1
					}
				}
				w = Str.from_utf8(bytes.sublist({ start: from, len: $i - from })) ? |_| { pos: at(start), message: "word is not valid UTF-8" }
				if w.starts_with("@") and w != "@" {
					k = U64.from_str(w.drop_prefix("@")) ? |_| { pos: at(start), message: "bad @n: ${w}" }
					match $nth {
						Nth(_) => return Err({ pos: at(start), message: "a line has one @n" })
						Unique => {
							$nth = Nth(k)
						}
					}
				} else {
					$toks = $toks.append({ text: w, pos: at(start) })
				}
			}
		}
		Ok(($toks, $nth))
	}
}

# ------------------------------------------------------------------ tests

expect {
	match Step.parse(every) {
		Ok(spec) => spec.steps.len() == 128 and spec.setup.len() == 10
		Err(_) => Bool.False
	}
}

## Round trip: parse, emit, read the lines: the same steps.
expect {
	match Step.parse(every) {
		Ok(spec) => Emit.read(Emit.lines(spec)).map_ok(Step.shape) == Ok(Step.shape(spec))
		Err(_) => Bool.False
	}
}

## Emitting again gives the same lines.
expect {
	match Step.parse(every) {
		Ok(spec) => Emit.read(Emit.lines(spec)).map_ok(Emit.lines) == Ok(Emit.lines(spec))
		Err(_) => Bool.False
	}
}

## F5: the lines of a stub with `:after`, `:chunks` and `:every`, and of `expect-request`, and the lines read back.
expect {
	text = "(test \"f\" (steps (stub-http \"s\" :url \"/s\" :status 200 :headers ((\"a\" \"b\")) :after 250 :chunks (\"x y\" \"z\") :every 40) (expect-request :url \"/s\" :method \"POST\" :header (\"X\" \"1\") :header (\"Y\" \"2\") :body \"{}\" :count 2) (expect-request :url \"/s\" :method \"GET\")))"
	want =
		\\test "f"
		\\stub-http "s" "/s" 200 "x yz" "a" "b" :after 250 :every 40 :chunks 2 "x y" "z"
		\\expect-request :url "/s" :method "POST" :header "X" "1" :header "Y" "2" :body "{}" :count 2
		\\expect-request :url "/s" :method "GET"
		\\
	match Step.parse(text) {
		Ok(spec) => Emit.lines(spec) == want and Emit.read(want).map_ok(Step.shape) == Ok(Step.shape(spec))
		Err(_) => Bool.False
	}
}

## KE0: the line of a press with `Primary+` and the key options, and the line read back.
expect {
	text = "(test \"k\" (steps (press \"Primary+S\" :code \"KeyS\" :composing :altgraph) (press (test-id \"t\") \"z\" :altgraph :code \"KeyW\")))"
	want =
		\\test "k"
		\\press focused "Primary+S" :code "KeyS" :composing :altgraph
		\\press test-id "t" "z" :code "KeyW" :altgraph
		\\
	match Step.parse(text) {
		Ok(spec) => Emit.lines(spec) == want and Emit.read(want).map_ok(Step.shape) == Ok(Step.shape(spec))
		Err(_) => Bool.False
	}
}

## The canonical lines of the design's example.
expect {
	text =
		\\(test "Counter"
		\\  (steps
		\\    (click (role button :name "+"))
		\\    (expect-text (label "count") "1")
		\\    (click (css "li" :nth 2))
		\\    (only blitz dvui (size 320 200))))
	want =
		\\test "Counter"
		\\click role button "+"
		\\expect-text label "count" "1"
		\\click css "li" @2
		\\only blitz dvui size 320 200 1
		\\
	Step.parse(text).map_ok(Emit.lines) == Ok(want)
}

## The lines of one host: no prefixes, the other hosts' steps gone.
expect {
	text =
		\\(test "h" (setup (args "-v")) (steps (click (label "a")) (only web (back)) (only blitz (scheme dark))))
	want =
		\\test "h"
		\\args "-v"
		\\click label "a"
		\\scheme dark
		\\
	(Step.parse(text) ?? { name: "", setup: [], steps: [] }) |> Emit.for_host(Blitz) == Ok(want)
}

## The driver lines: the runner's app only, each step with its place.
expect {
	text =
		\\(test "d"
		\\  (setup (app "a.roc") (app "b.roc" dvui))
		\\  (steps
		\\    (click (role button :name "+"))
		\\    (only dvui (expect-calls 1))))
	blitz =
		\\test "d"
		\\app "a.roc" html
		\\click role button "+" # 4:5
		\\
	dvui =
		\\test "d"
		\\app "b.roc" dvui
		\\click role button "+" # 4:5
		\\expect-calls 1 # 5:16
		\\
	Emit.driver(text, Blitz) == Lines(blitz) and Emit.driver(text, Dvui) == Lines(dvui)
}

## The driver lines read back as the runner's steps (the places are comments).
expect {
	text = "(test \"r\" (setup (app \"a.roc\")) (steps (click (css \"#a\" :nth 1)) (expect-text (label \"x # y\") \"1\")))"
	match Emit.driver(text, Blitz) {
		Lines(lines) => Emit.read(lines).map_ok(|sp| sp.steps.map(|p| p.step)) == Ok([Click({ by: Css("#a"), nth: Nth(1) }, Step.ptr0), ExpectText({ by: Label("x # y"), nth: Unique }, "1")])
		Verdict(_) => Bool.False
	}
}

## With a default app, a spec that names none of the runner's vocabulary runs
## it; its own app of that vocabulary wins.
expect {
	none = "(test \"n\" (setup (app \"a.roc\")) (steps (expect-law)))"
	own = "(test \"o\" (setup (app \"b.roc\" dvui)) (steps (expect-law)))"
	Emit.driver_for(none, Dvui, Ok("d.roc")) == Lines("test \"n\"\napp \"d.roc\" dvui\nexpect-law # 1:40\n")
		and Emit.driver_for(own, Dvui, Ok("d.roc")) == Emit.driver(own, Dvui)
}

## The Android runner (`boink test --host=android`) runs the app under test in the
## view `android`, and keeps its `only android` steps.
expect {
	text = "(test \"n\" (steps (expect-law) (only android (host-answer \"share\" \"ok\"))))"
	Emit.driver_for(text, Android, Ok("app.roc")) == Lines("test \"n\"\napp \"app.roc\" android\nexpect-law # 1:18\nhost-answer \"share\" \"ok\" # 1:45\n")
}

## With no app, the Android runner refuses the spec.
expect {
	text = "(test \"n\" (steps (expect-law)))"
	Emit.driver(text, Android) == Verdict("test \"n\"\nerror 1:1: the android runner needs an app of the android vocabulary: (setup (app \"PATH.roc\" android))\n")
}

## A runner that runs nothing gets its verdict lines: a refused step, no app of
## its vocabulary, a spec that does not parse.
expect {
	refused = Emit.driver("(test \"r\" (setup (app \"a.roc\" dvui)) (steps\n  (expect-port-sent \"p\" 1 \"v\")))", Dvui)
	no_app = Emit.driver("(test \"n\" (setup (app \"a.roc\")) (steps (expect-law)))", Dvui)
	bad = Emit.driver("(test \"b\" (steps (clik)))", Dvui)
	refused == Verdict("test \"r\"\nerror 2:3: expect-port-sent does not run on dvui: the DVUI platform has no ports; put it in (only ...) for the other hosts\n")
		and no_app == Verdict("test \"n\"\nerror 1:1: the dvui runner needs an app of the dvui vocabulary: (setup (app \"PATH.roc\" dvui))\n")
		and bad == Verdict("error 1:18: unknown step clik\n")
}

## Two apps of one vocabulary are one too many.
expect {
	match Step.parse("(test \"t\" (setup (app \"a.roc\") (app \"b.roc\" html)) (steps (expect-law)))") {
		Err(p) => Scm.describe(p) == "1:32: app is given more than once"
		Ok(_) => Bool.False
	}
}

## A host line: its words quoted, its pick bare, so a driver's tokenizer sees the
## old script line; `until` repeats a host check.
expect {
	text = "(test \"h\" (setup (app \"a.roc\")) (steps (only blitz (host route GET \"/x\" 200 \"a b\" 40) (host toggle \"#x\" @2) (until 50 (host expect running 0)))))"
	want =
		\\test "h"
		\\app "a.roc" html
		\\host "route" "GET" "/x" "200" "a b" "40" # 1:52
		\\host "toggle" "#x" @2 # 1:87
		\\until 50 host "expect" "running" "0" # 1:109
		\\
	Emit.driver(text, Blitz) == Lines(want)
}

## A spec for the web runner only: every other runner skips it with one line,
## before its steps are read (a served-page check refused there is not an error).
expect {
	text = "(test \"w\" (setup (page \"/a/\") (hosts web)) (steps (expect-status \"/a/\" 200) (expect-hydrated)))"
	skipped = Verdict("skip \"w\" only web\n")
	Emit.driver(text, Blitz) == skipped and Emit.driver(text, Dvui) == skipped and Emit.driver(text, DvuiWalk) == skipped
}

## The served-page checks' lines; the web setup is not in a driver's lines.
expect {
	text = "(test \"s\" (setup (app \"a.roc\") (page \"/p\") (hosts web blitz)) (steps (expect-header \"/p\" Content-Type \"text/html\") (expect-body-lacks \"http://x.test/\" \"a b\")))"
	lines =
		\\test "s"
		\\app "a.roc" html
		\\page "/p"
		\\hosts web blitz
		\\expect-header "/p" "Content-Type" "text/html"
		\\expect-body-lacks "http://x.test/" "a b"
		\\
	refused = Verdict("test \"s\"\nerror 1:70: expect-header does not run on blitz: a check of a served page (an HTTP response, hydration); the web runner reads it; put it in (only ...) for the other hosts\n")
	Step.parse(text).map_ok(Emit.lines) == Ok(lines) and Emit.driver(text, Blitz) == refused
}

## `bare` (docs/BOINK_SPECS.md 6.11) is a line of its own, read back the same; the Blitz
## and DVUI drivers ignore it: it is not in their lines.
expect {
	text = "(test \"b\" (setup (app \"a.roc\") (bare) (hosts web blitz)) (steps (click (css \"#a\"))))"
	lines = "test \"b\"\napp \"a.roc\" html\nbare\nhosts web blitz\nclick css \"#a\"\n"
	spec = Step.parse(text) ?? { name: "", setup: [], steps: [] }
	Emit.lines(spec) == lines
		and Emit.read(lines).map_ok(|sp| sp.setup) == Ok([App({ path: "a.roc", view: Html }), Bare, Hosts([Web, Blitz])])
		and Emit.driver(text, Blitz) == Lines("test \"b\"\napp \"a.roc\" html\nclick css \"#a\" # 1:65\n")
}

## A verb with a spec step is not a host line; a host step is in `only`; the walk's
## steps are refused on the engine; the drivers take a location (DV3).
expect {
	typed = Step.parse("(test \"t\" (steps (only blitz (host expect text \"#a\" \"1\"))))").map_err(Scm.describe)
	bare = Step.parse("(test \"t\" (steps (host route GET \"/x\" 200 \"\")))").map_err(Scm.describe)
	walk = Emit.driver("(test \"w\" (setup (app \"a.roc\" dvui)) (steps (pointer-move (label \"a\"))))", Dvui)
	walked = Emit.driver("(test \"w\" (setup (app \"a.roc\" dvui)) (steps (pointer-move (label \"a\"))))", DvuiWalk)
	place = Emit.driver("(test \"l\" (setup (app \"a.roc\" dvui) (initial-location \"/a\")) (steps (expect-law)))", Dvui)
	typed == Err("1:30: host expect has a spec step: write (expect-text ...)")
		and bare == Err("1:18: host is a host step; put it in (only HOST ...)")
		and walk == Verdict("test \"w\"\nerror 1:45: pointer-move does not run on dvui: the DVUI driver does not read it yet; put it in (only ...) for the other hosts\n")
		and walked == Lines("test \"w\"\napp \"a.roc\" dvui\npointer-move label \"a\" # 1:45\n")
		and place == Lines("test \"l\"\napp \"a.roc\" dvui\ninitial-location \"/a\"\nexpect-law # 1:69\n")
}

## The checkpoint (RT1b): its canonical line, the kinds in their order; read back the same.
expect {
	text = "(test \"r\" (steps (click (css \"#a\")) (expect-react \"plus\") (expect-react \"drop\" :skip holes writes :at-most ix calls)))"
	want =
		\\test "r"
		\\click css "#a"
		\\expect-react "plus"
		\\expect-react "drop" :at-most calls ix :skip writes holes
		\\
	match Step.parse(text) {
		Ok(spec) => Emit.lines(spec) == want and Emit.read(want).map_ok(Step.shape) == Ok(Step.shape(spec))
		Err(_) => Bool.False
	}
}

## Every quoted text survives, whatever it holds.
expect Emit.quote("a\"b\\c\nd\te\rf") == "\"a\\\"b\\\\c\\nd\\te\\rf\""
expect Emit.dec(1) == "1" and Emit.dec(0.25) == "0.25" and Emit.dec(-0.5) == "-0.5"

## The line reader: comments, blank lines, errors at their line and column.
expect {
	lines =
		\\# a comment
		\\test "t"
		\\
		\\click css "#a" @1  # trailing comment
	Emit.read(lines).map_ok(|s| s.steps.map(|p| p.step)) == Ok([Click({ by: Css("#a"), nth: Nth(1) }, Step.ptr0)])
}

read_problem : Str -> Str
read_problem = |text|
	match Emit.read(text) {
		Ok(_) => "read"
		Err(p) => Scm.describe(p)
	}

expect read_problem("click label \"a\"\n") == "1:1: the step lines start with test \"NAME\""
expect read_problem("test \"t\"\nclick label \"a\" @1 @2\n") == "2:20: a line has one @n"
expect read_problem("test \"t\"\nexpect-law @1\n") == "2:1: @1 without a locator"
expect read_problem("test \"t\"\nclick label \"a\nb\n") == "2:13: unterminated string"
expect read_problem("test \"t\"\ndblclick label \"a\" \"b\"\n") == "2:20: dblclick has an extra argument b"
expect read_problem("test \"t\"\nclick\n") == "2:1: click needs a locator"
expect read_problem("test \"t\"\nclick label \"a\"\nargs \"x\"\n") == "3:1: the setup line args comes after a step"
expect read_problem("test \"t\"\nlabels\n") == "2:1: labels is a host step; put it in (only HOST ...)"
expect read_problem("test \"t\"\nonly web only dvui labels\n") == "2:10: only blocks do not nest"
expect read_problem("test \"t\"\nrun-effect 0\n") == "2:12: the effect occurrence is one-based"

## The list steps of the macOS runner (step M6): host steps of an `only macos` block, in the
## canonical lines and back; outside an `only` block they are refused.
expect {
	text =
		\\(test "l" (steps (only macos (scroll (css "list") 500 17) (expect-rows (css "list") 1000) (expect-views (css "list") 1 40))))
	want =
		\\test "l"
		\\only macos scroll css "list" 500 17
		\\only macos expect-rows css "list" 1000
		\\only macos expect-views css "list" 1 40
		\\
	match Step.parse(text) {
		Ok(spec) => Emit.lines(spec) == want and Emit.read(Emit.lines(spec)).map_ok(Step.shape) == Ok(Step.shape(spec))
		Err(_) => Bool.False
	}
}

## The AppKit counter check of the macOS runner (step M17).
expect {
	text =
		\\(test "k" (steps (only macos (expect-appkit makeView 1 40) (expect-appkit ops 0 3000))))
	want =
		\\test "k"
		\\only macos expect-appkit makeView 1 40
		\\only macos expect-appkit ops 0 3000
		\\
	match Step.parse(text) {
		Ok(spec) => Emit.lines(spec) == want and Emit.read(Emit.lines(spec)).map_ok(Step.shape) == Ok(Step.shape(spec))
		Err(_) => Bool.False
	}
}

## Storage and picked files (M11, M13): the setup's store and files, the steps that pick,
## drop, reload and check, as canonical lines and back; a pick names a file of the setup.
expect {
	text =
		\\(test "f" (setup (local-storage "laps" "[1]") (session-storage "tab" "2") (file "a.txt" "text/plain" "hi")) (steps (files (role button :name "Choose") "a.txt") (drop (css "drop-zone") "a.txt") (reload) (expect-storage "laps" "[1]") (expect-no-storage "x") (storage-changed "k" "v") (storage-changed "k") (expect-saved "a.txt" "hi")))
	want =
		\\test "f"
		\\local-storage "laps" "[1]"
		\\session-storage "tab" "2"
		\\file "a.txt" "text/plain" "hi"
		\\files role button "Choose" "a.txt"
		\\drop css "drop-zone" "a.txt"
		\\reload
		\\expect-storage "laps" "[1]"
		\\expect-no-storage "x"
		\\storage-changed "k" "v"
		\\storage-changed "k"
		\\expect-saved "a.txt" "hi"
		\\
	bad = Step.parse("(test \"g\" (steps (files (css \"x\") \"none.txt\")))")
	match Step.parse(text) {
		Ok(spec) => Emit.lines(spec) == want and Emit.read(Emit.lines(spec)).map_ok(Step.shape) == Ok(Step.shape(spec)) and bad.is_err() and Step.for_host(spec, Blitz).is_ok()
		Err(_) => Bool.False
	}
}

## Row EV4: the options of a pointer step are in its line, in the order of `Step.ptr_opts`, and
## none for the defaults (the other runners' lines stay as they were).
expect {
	lines = "test \"p\"\nclick css \"#a\"\nclick css \"#a\" :button secondary :mods \"Primary+Shift\" :kind pen :pressure 0.5 :clicks 2 :id 3\ncontext-click css \"#a\" :kind touch\nlong-press css \"#a\"\nlong-press css \"#a\" :ms 300\npointer-cancel css \"#a\" :id 2\nwheel css \"#a\" -40 :mods \"Control\" :zoom\n"
	match Emit.read(lines) {
		Ok(sp) => Emit.lines(sp) == lines
		Err(_) => Bool.False
	}
}
