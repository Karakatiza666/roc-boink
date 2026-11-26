# The web spec runner (docs/BOINK_SPECS.md 6): runs `.scm` specs against the web
# build of their apps in headless Chromium, through roc-playwright, and prints the
# verdict lines of docs/BOINK_SPECS.md 3.4, the same lines as the native runner
# (`packages/spec/Native.roc`) for a spec both run.
#
#   web FILE.scm...
#
# One browser for all specs, one page load for each. The app is the spec's
# `(setup (app PATH))`: `DIR/NAME.roc` or `DIR/NAME/app.roc`, built to
# build/OPT/NAME.wasm and served at `$JOY_E2E_URL/NAME/` (platforms/web/www/serve.mjs,
# the check host), opened with
# `?manual-time`, so serve.mjs puts the test clock (platforms/web/www/test-clock.js,
# `window.testClock`) in the page. Locators search `#app`. The exit
# status is 1 when a spec failed, 2 on a bad command line.
# scripts/spec-web.sh builds the apps, starts the server and runs this.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.32.0/3MnQnCrtfe6XS5qx58MnAGU6iWk8i1N24MYfoejcWeax.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
	spec: "../../packages/spec/main.roc",
}

import pf.Cmd
import pf.Duration
import pf.Env
import pf.IOErr
import pf.OsStr
import pf.Path
import pf.Sleep
import pf.Stderr
import pf.Stdout
import playwright.Playwright exposing [assert!]
import spec.Emit
import spec.Scm
import spec.Step
import Missing

main! = |raw_args| {
	files = raw_args.map(|a| OsStr.to_str_try(a) ?? "")
	if files.is_empty() or files.any(|f| f.starts_with("--")) {
		Stderr.line!("usage: web FILE.scm...") ?? {}
		return Err(Exit(2))
	}
	base = Env.var_str!("JOY_E2E_URL") ?? "http://127.0.0.1:8788"
	{ browser, page } = Playwright.launch_page_with!(
		{ new: Cmd.new, os_str: OsStr.from_str, spawn!: Cmd.Command.spawn_leashed!, millis: Duration.millis },
		{ timeout: TimeoutMilliseconds(5000) },
	)?
	var $failed = Bool.False
	for file in files {
		lines = match Path.read_bytes!(Path.unix(file)) {
			Ok(bytes) =>
				match Str.from_utf8(bytes) {
					Ok(source) => run!(page, base, source)
					Err(_) => { ok: Bool.False, lines: ["error 1:1: ${file} is not UTF-8"] }
				}
			Err(PathErr(e, _)) => { ok: Bool.False, lines: ["error 1:1: ${file}: ${IOErr.to_str(e)}"] }
		}
		if !lines.ok {
			$failed = Bool.True
		}
		Stdout.write!(Str.join_with(lines.lines, "\n").concat("\n"))?
	}
	browser.close!()?
	if ($failed) Err(Exit(1)) else Ok({})
}

## Run one spec on a fresh page: its verdict lines, and whether every step passed.
run! = |page, base, source| {
	spec = match Step.parse(source) {
		Ok(s) => s
		Err(problem) => return { ok: Bool.False, lines: ["error ${Scm.describe(problem)}"] }
	}
	head = "test ${Emit.quote(spec.name)}"
	error = |pos, message| { ok: Bool.False, lines: [head, "error ${Scm.describe({ pos, message })}"] }
	placed = match Step.for_host(spec, Web) {
		Ok(ps) => ps
		Err(problem) => return { ok: Bool.False, lines: [head, "error ${Scm.describe(problem)}"] }
	}
	# The steps this runner does not run yet, refused as `Step.for_host` refuses.
	for p in placed {
		match refusal(p.step) {
			Ok(why) => return error(p.pos, "${Step.name(p.step)} does not run on web: ${why}; put it in (only ...) for the other hosts")
			Err(_) => {}
		}
	}
	app_name = match app_of(spec.setup) {
		Ok(name) => name
		Err(why) => return error({ line: 1, column: 1 }, why)
	}
	location = spec.setup.fold("/", |acc, s| match s {
		InitialLocation(l) => l
		_ => acc
	})
	match open!(page, "${base}/${app_name}/?manual-time", location) {
		Ok({}) => {}
		Err(why) => return error({ line: 1, column: 1 }, "the page did not open: ${why}")
	}
	var $st = { back: 0.U64, forward: 0.U64 }
	var $lines = [head]
	var $failed = 0.U64
	var $n = 0.U64
	for p in placed {
		$n = $n + 1
		line = Emit.step(p.step)
		if $failed != 0 {
			$lines = $lines.append("skip ${$n.to_str()} ${line}")
		} else {
			match step!(page, $st, p.step) {
				Ok(next) => {
					$st = next
					$lines = $lines.append("ok ${$n.to_str()} ${line}")
				}
				Err(why) => {
					$failed = $n
					# One line: a Playwright message has newlines.
					reason = Str.join_with(why.split_on("\n").map(Str.trim).keep_if(|w| !w.is_empty()), " ")
					$lines = $lines.append("fail ${$n.to_str()} ${line} # ${Scm.describe({ pos: p.pos, message: reason })}")
				}
			}
		}
	}
	total = placed.len().to_str()
	last = if ($failed == 0) "passed ${total} of ${total}" else "failed at step ${$failed.to_str()} of ${total}"
	{ ok: $failed == 0, lines: $lines.append(last) }
}

## Call the test clock (platforms/web/www/test-clock.js): `testClock.CALL`, as a string.
clock! = |page, call| {
	got = page.evaluate!("window.testClock ? 'ok ' + String(testClock.${call}) : 'none'").map_err(Str.inspect)?
	match got.split_on(" ") {
		["ok", n] => Ok(n)
		_ => Err("the page has no test clock (serve.mjs gives it to a page URL with manual-time)")
	}
}

## The app's name on the dev server: NAME for `DIR/NAME.roc` and `DIR/NAME/app.roc`
## (the server serves `build/OPT/NAME.wasm` at `/NAME/`).
app_of : List(Step.Setup) -> Try(Str, Str)
app_of = |setup| {
	path = match setup.fold(Err(NoApp), |acc, s| match s {
		App(a) => Ok(a.path)
		_ => acc
	}) {
		Ok(p) => p
		Err(NoApp) => return Err("the web runner needs the app: (setup (app \"PATH.roc\"))")
	}
	match path.split_on("/").drop_last(if (path.ends_with("/app.roc")) 1 else 0).last() {
		Ok(name) if !name.is_empty() => Ok(name.drop_suffix(".roc"))
		_ => Err("no app name in ${Emit.quote(path)}")
	}
}

## Load the app's page and wait for the mount. Until the
## mount ends, `window.app` is the `<div id="app">` (a named element), so the
## wait looks for `app.stats`. Then set the location the spec starts at (no
## `popstate`: the native runner fires no `url` subscription at the start either).
open! = |page, url, location| {
	page.navigate!(url).map_err(Str.inspect)?
	js = "(async () => { for (let i = 0; i < 500 && !window.app?.stats; i++) await new Promise((r) => setTimeout(r, 10)); if (!window.app?.stats) return 'the app did not mount'; history.replaceState(null, '', ${js_str(location)}); return '' })()"
	why = page.evaluate!(js).map_err(Str.inspect)?
	if (why.is_empty()) Ok({}) else Err(why)
}

# ---------------------------------------------------------------- locators

## The Playwright selector of a locator, inside `#app`. `:nth K` is `nth=K`.
selector : Step.Loc -> Str
selector = |loc|
	match loc.nth {
		Unique => all_of(loc.by)
		Nth(k) => "${all_of(loc.by)} >> nth=${k.to_str()}"
	}

## The selector of every element a locator kind matches, inside `#app`.
## Role and text names match exactly (`s`), after collapsing spaces, as `Dom`.
all_of : Step.By -> Str
all_of = |by|
	match by {
		Role({ role, name }) => "#app >> role=${role}[name=${js_str(name)}s]"
		Label(t) => "#app >> internal:label=${js_str(t)}s"
		Text(t) => "#app >> internal:text=${js_str(t)}s"
		TestId(t) => "#app >> internal:testid=[data-testid=${js_str(t)}s]"
		Css(s) => "#app >> css=${s}"
	}

## A quoted string for a selector or a script.
js_str : Str -> Str
js_str = |s| {
	escaped = s.replace_each("\\", "\\\\").replace_each("\"", "\\\"").replace_each("\n", "\\n").replace_each("\r", "\\r").replace_each("\t", "\\t")
	"\"${escaped}\""
}

# ---------------------------------------------------------------- steps

## The steps the web runner does not run yet, and why.
refusal : Step -> Try(Str, [Runs])
refusal = |s|
	match s {
		StubHttp(_) | StubHttpReject(_) | RunEffect(_) | ExpectPendingEffects(_) => Ok("HTTP stubs come with SP5 (roc-playwright with_routes!)")
		AnswerPort(_) | ExpectPortSent(_) | EmitPort(_) => Ok("ports come with SP5")
		ExpectAllocs(_) => Ok("allocation limits come with SP5")
		ExpectTasks(_) => Ok("task names come with SP5")
		DevSave | DevError(_) => Ok("dev mode is not on the check host")
		_ if Step.is_host(s) => Ok("a host step of another runner")
		_ => Err(Runs)
	}

## Run one step. The state is the history the runner made (`navigate`), so
## `back` and `forward` stay on the app's page, as on the native runner.
step! = |page, st, s|
	match s {
		Click(loc) => page.find(selector(loc)).click!().map_err(Str.inspect).map_ok(|_| st)
		Fill(loc, text) => page.find(selector(loc)).fill!(text).map_err(Str.inspect).map_ok(|_| st)
		Check(loc) => page.find(selector(loc)).check!().map_err(Str.inspect).map_ok(|_| st)
		Uncheck(loc) => page.find(selector(loc)).uncheck!().map_err(Str.inspect).map_ok(|_| st)
		SelectOption(loc, want) => Missing.select_option!(page, selector(loc), want).map_ok(|_| st)
		Press({ target, chord }) => {
			(key, mods) = key_of(chord)?
			done = match target {
				Focused => Playwright.key_press_targetless!(page, key, mods)
				At(loc) => Playwright.key_press!(page, selector(loc), key, mods)
			}
			done.map_err(Str.inspect).map_ok(|_| st)
		}
		Focus(loc) => Missing.focus!(page, selector(loc)).map_ok(|_| st)
		Blur(loc) => Missing.blur!(page, selector(loc)).map_ok(|_| st)
		Submit(loc) => Missing.submit!(page, selector(loc)).map_ok(|_| st)
		# An in-app move: `pushState`, then the `popstate` the url subscriptions hear.
		Navigate(location) => {
			_ = page.evaluate!("(() => { history.pushState(null, '', ${js_str(location)}); dispatchEvent(new PopStateEvent('popstate')); return '' })()").map_err(Str.inspect)?
			Ok({ back: st.back + 1, forward: 0 })
		}
		Back =>
			if st.back == 0 {
				Err("there is no page to go back to")
			} else {
				page.go_back!().map_err(Str.inspect)?
				Ok({ back: st.back - 1, forward: st.forward + 1 })
			}
		Forward =>
			if st.forward == 0 {
				Err("there is no page to go forward to")
			} else {
				page.go_forward!().map_err(Str.inspect)?
				Ok({ back: st.back + 1, forward: st.forward - 1 })
			}
		PointerMove(loc) => page.find(selector(loc)).hover!().map_err(Str.inspect).map_ok(|_| st)
		PointerDown(loc) => Missing.pointer_down!(page, selector(loc)).map_ok(|_| st)
		ExpectText(loc, want) => claim!(st, page.find(selector(loc)).has_text(want))
		ExpectValue(loc, want) => claim!(st, page.find(selector(loc)).has_value(want))
		ExpectVisible(loc) => claim!(st, page.find(selector(loc)).is_visible())
		ExpectAbsent(loc) =>
			match loc.nth {
				Unique => claim!(st, page.find_all(all_of(loc.by)).none_visible())
				Nth(_) => claim!(st, page.find(selector(loc)).is_hidden())
			}
		ExpectAttr({ target, name, value }) => claim!(st, page.find(selector(target)).has_attribute(name, value))
		ExpectNoAttr({ target, name }) =>
			match page.find(selector(target)).attribute!(name) {
				Ok(v) => Err("${name} is ${Emit.quote(v)}")
				Err(AttributeNotFound) => Ok(st)
				Err(e) => Err(Str.inspect(e))
			}
		ExpectChecked(loc, want) => claim!(st, if (want) page.find(selector(loc)).is_checked() else page.find(selector(loc)).is_unchecked())
		ExpectDisabled(loc, want) => claim!(st, if (want) page.find(selector(loc)).is_disabled() else page.find(selector(loc)).is_enabled())
		ExpectFocused(loc) => Missing.is_focused!(page, selector(loc)).map_ok(|_| st)
		ExpectLocation(want) => {
			got = page.evaluate!("location.pathname + location.search + location.hash").map_err(Str.inspect)?
			if (got == want) Ok(st) else Err("the location is ${Emit.quote(got)}")
		}
		ExpectTitle(want) => claim!(st, page.has_title(want))
		# Every match, as the native runner: `:nth` does not narrow a count.
		ExpectCount(loc, want) => claim!(st, page.find_all(all_of(loc.by)).has_count(want))
		TickInterval(period) => {
			n = clock!(page, "tick(${period.to_str()})")?
			if (n != "0") Ok(st) else Err("no interval of ${period.to_str()} ms is mounted")
		}
		# The Boink checks read the check host (runtime.js): engine state, not the DOM.
		ExpectLaw => {
			got = page.evaluate!("app.promises.length > 0 ? 'promises: ' + app.promises.join(' | ') : app.law.fails === 0 ? '' : JSON.stringify(app.law.first)").map_err(Str.inspect)?
			if (got.is_empty()) Ok(st) else Err("the render law: ${got}")
		}
		ExpectCalls(want) => stat!(page, st, "app.stats.calls", want)
		ExpectWrites(want) => stat!(page, st, "app.stats.ops", want)
		ExpectBlocks(want) => stat!(page, st, "app.liveBlocks()", want)
		ExpectSubs(want) => stat!(page, st, "app.subs()", want)
		MarkNode(loc, name) => Missing.mark!(page, selector(loc), name).map_ok(|_| st)
		ExpectSameNode(loc, name) => Missing.same!(page, selector(loc), name).map_ok(|_| st)
		Advance(ms) => clock!(page, "advance(${ms.to_str()})").map_ok(|_| st)
		Wait(ms) => {
			_ = Sleep.millis!(ms)
			Ok(st)
		}
		# Repeat the check every 50 ms until it holds, at most `ms` ms (and one more try).
		Until({ ms, check }) => {
			var $left = ms / 50 + 1
			var $last = Err("no try")
			while $left > 0 {
				$left = $left - 1
				$last = step!(page, st, check)
				match $last {
					Ok(_) => break
					Err(_) => {}
				}
				_ = Sleep.millis!(50)
			}
			$last
		}
		_ => Err("${Step.name(s)} does not run on web")
	}

## Assert a roc-playwright claim (it waits up to the page timeout for it to hold).
claim! = |st, c| assert!(c).map_err(Str.inspect).map_ok(|_| st)

## A number the check host keeps, which must be `want`.
stat! = |page, st, js, want| {
	got = page.evaluate!("String(${js})").map_err(Str.inspect)?
	if (got == want.to_str()) Ok(st) else Err("got ${got}")
}

## A chord as roc-playwright's key and modifiers. roc-playwright names keys by
## a closed union (no key by its name), so a key outside it is an error.
key_of : Step.Chord -> Try((Playwright.Key, List(Playwright.Modifier)), Str)
key_of = |c| {
	mods = [(c.ctrl, Control), (c.alt, Alt), (c.shift, Shift), (c.meta, Meta)].keep_if(|(held, _)| held).map(|(_, m)| m)
	letter_keys = [KeyA, KeyB, KeyC, KeyD, KeyE, KeyF, KeyG, KeyH, KeyI, KeyJ, KeyK, KeyL, KeyM, KeyN, KeyO, KeyP, KeyQ, KeyR, KeyS, KeyT, KeyU, KeyV, KeyW, KeyX, KeyY, KeyZ]
	digit_keys = [Digit0, Digit1, Digit2, Digit3, Digit4, Digit5, Digit6, Digit7, Digit8, Digit9]
	named = [
		("Escape", Escape), ("Enter", Enter), ("Tab", Tab), ("Backspace", Backspace), ("Delete", Delete),
		("Insert", Insert), ("Space", Space), (" ", Space), ("ArrowUp", ArrowUp), ("ArrowDown", ArrowDown),
		("ArrowLeft", ArrowLeft), ("ArrowRight", ArrowRight), ("Home", Home), ("End", End),
		("PageUp", PageUp), ("PageDown", PageDown), ("-", Minus), ("=", Equal), (",", Comma),
		(".", Period), ("/", Slash), (";", Semicolon), ("'", Quote), ("`", Backquote),
		("[", BracketLeft), ("]", BracketRight), ("\\", Backslash),
	]
	bytes = c.key.to_utf8()
	match bytes {
		[b] if b >= 'a' and b <= 'z' => Ok((letter_keys.get((b - 'a').to_u64()) ?? KeyA, mods))
		# An upper-case letter is Shift and the letter (the event also says Shift).
		[b] if b >= 'A' and b <= 'Z' => Ok((letter_keys.get((b - 'A').to_u64()) ?? KeyA, if (c.shift) mods else mods.append(Shift)))
		[b] if b >= '0' and b <= '9' => Ok((digit_keys.get((b - '0').to_u64()) ?? Digit0, mods))
		_ =>
			match named.find_first(|(n, _)| n == c.key) {
				Ok((_, k)) => Ok((k, mods))
				Err(_) => Err("roc-playwright has no key ${Emit.quote(c.key)}: its Key union names letters, digits and a few named keys")
			}
	}
}
