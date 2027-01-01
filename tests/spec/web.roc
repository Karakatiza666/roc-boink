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
# `window.testClock`: intervals, animations and frames) in the page, which is the app's
# page as served, with its own stylesheets. A spec with `(setup (bare))` adds `&bare`: the
# page without its stylesheets, as the Blitz window (BOINK_SPECS 6.11; the parity specs
# of tests/parity/specs). After each action the runner gives the clock the
# animations it started (`testClock.sync`). A spec that changed the viewport or the media
# preferences (`size`, `scheme`, `motion`) leaves the next one Playwright's defaults again.
# Locators search `#app`. The exit
# status is 1 when a spec failed, 2 on a bad command line.
# scripts/spec-web.sh builds the apps, starts the server and runs this.
#
#   web [--base URL] FILE.scm...
#
# The run's base URL is URL, else `$JOY_E2E_URL`. A spec with `(setup (page PATH))`
# (docs/BOINK_SPECS.md 6.6) opens URL + PATH as its server sends it: a page of an
# external server, such as a basic-webserver app, with no `manual-time` and so no
# test clock (the steps that need it are refused, `Step.page_refusal`), and needs no
# app. The served-page checks read the raw HTTP response of a URL (basic-cli's
# `Http.send!`: no browser, no redirect followed; `http` is the package of its types, at
# the version basic-cli pins) and the hydration of the page. A
# spec whose `(hosts ...)` does not name `web` gives one `skip` line.
#
#   web --base URL --at-base FILE.scm...
#
# `boink test --host=web` (zig/boink/src/spectest.zig): its test server serves one app at the
# base URL itself, not at `/NAME/`. The app of each spec is that app, so a spec needs no
# `(setup (app ...))`, the start location is under the path of URL, and the app's key prefix in
# its store is that path (`storagePrefix` of boink's boot: `/:` at the root). A `(page PATH)`
# is URL + PATH, as above.
app [main!] {
	http: "https://github.com/roc-lang/http/releases/download/1.0.0/6ZUwqYhCS8PU9Mo6MF7oV82ET2o7KYb57CLKDq4cq4sS.tar.zst",
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.33.0/Fq5bDZLSFweKhmVmrg3pQQykCJmvqZsmijkN9fLwARv2.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
	spec: "../../packages/spec/main.roc",
}

import pf.Cmd
import pf.Duration
import pf.Env
import pf.Http
import http.Request
import http.Response
import pf.IOErr
import pf.OsStr
import pf.Path
import pf.Sleep
import pf.Stderr
import pf.Stdout
import playwright.Playwright exposing [assert!]
import spec.Emit
import spec.React
import spec.Scm
import spec.Step
import Missing
import "quiet.js" as quiet_js : Str

## The environment of the Playwright driver, and so of the browser it starts: this program's,
## without DISPLAY, WAYLAND_DISPLAY, DBUS_SESSION_BUS_ADDRESS, XAUTHORITY and SSH_AUTH_SOCK
## (HD3). The browser is headless; with them it could reach the caller's desktop, session bus,
## X cookie and SSH agent.
browser_env! = |{}| Env.dict!().keep_if(|(name, _)| !(["DISPLAY", "WAYLAND_DISPLAY", "DBUS_SESSION_BUS_ADDRESS", "XAUTHORITY", "SSH_AUTH_SOCK"].contains(name.display())))

main! = |raw_args| {
	args = raw_args.map(|a| OsStr.to_str_try(a) ?? "")
	(base_arg, after_base) = match args {
		["--base", url, .. as rest] => (Ok(url), rest)
		_ => (Err(NoBase), args)
	}
	(at_base, files) = match after_base {
		["--at-base", .. as rest] if base_arg.is_ok() => (Bool.True, rest)
		_ => (Bool.False, after_base)
	}
	if files.is_empty() or files.any(|f| f.starts_with("--")) {
		Stderr.line!("usage: web [--base URL [--at-base]] FILE.scm...") ?? {}
		return Err(Exit(2))
	}
	base = (base_arg ?? (Env.var_str!("JOY_E2E_URL") ?? "http://127.0.0.1:8788")).drop_suffix("/")
	served_at = if (at_base) AtBase(path_of(base)) else Named
	driver_env = browser_env!({})
	# The `ime` step's DevTools port (SPEC_CDP_PORT, scripts/spec-web.sh), and the clipboard
	# that `(host clipboard ...)` writes and Ctrl+V reads (JF1).
	cdp = match Env.var_str!("SPEC_CDP_PORT") {
		Ok(p) if U64.from_str(p).is_ok() => ["--remote-debugging-port=${p}"]
		_ => []
	}
	# SPEC_WEBGPU=1 (zig build spec-web-gpu): WebGPU in the headless shell (SwiftShader with no GPU).
	webgpu = match Env.var_str!("SPEC_WEBGPU") {
		Ok("1") => ["--enable-unsafe-webgpu"]
		_ => []
	}
	{ browser, page } = Playwright.launch_page_with!(
		{ new: |program| Cmd.new(program).clear_envs().envs(driver_env), os_str: OsStr.from_str, spawn!: Cmd.Command.spawn_leashed!, millis: Duration.millis },
		{ timeout: TimeoutMilliseconds(5000), args: cdp.concat(webgpu), permissions: ["clipboard-read", "clipboard-write"] },
	)?
	match setup!(page) {
		Ok({}) => {}
		Err(why) => {
			Stderr.line!("web: ${why}") ?? {}
			return Err(Exit(1))
		}
	}
	var $failed = Bool.False
	var $env = Bool.False
	var $k = 0.U64
	for file in files {
		$k = $k + 1
		if $env {
			match Missing.reset!(page) {
				Ok(_) => {}
				Err(why) => {
					Stderr.line!("web: the viewport and media did not reset: ${why}") ?? {}
					return Err(Exit(1))
				}
			}
		}
		lines = match Path.read_bytes!(Path.unix(file)) {
			Ok(bytes) =>
				match Str.from_utf8(bytes) {
					Ok(source) => run!(page, { base, served_at }, source, $k)
					Err(_) => { ok: Bool.False, lines: ["error 1:1: ${file} is not UTF-8"], env: Bool.False }
				}
			Err(PathErr(e, _)) => { ok: Bool.False, lines: ["error 1:1: ${file}: ${IOErr.to_str(e)}"], env: Bool.False }
		}
		$env = lines.env
		if !lines.ok {
			$failed = Bool.True
		}
		Stdout.write!(Str.join_with(lines.lines, "\n").concat("\n"))?
	}
	browser.close!()?
	if ($failed) Err(Exit(1)) else Ok({})
}

## The runner's init scripts, in every document the page loads from now on: the count of
## what can still reply to the app (tests/spec/quiet.js, `quiet!`) and the marks guard
## (`marks_js`). Then one protocol call of `Missing.on!` on the blank page, so a driver
## without it fails the run at once (`Missing.check_calls!`).
setup! = |page| {
	Missing.init_script!(page, quiet_js)?
	Missing.init_script!(page, marks_js)?
	Missing.init_script!(page, fatal_js)?
	Missing.check_calls!(page)
}

## The `onFatal` hook (KT6): the shared page (platforms/web/www/index.html) gives
## `window.testFatal` to `mount` as `onFatal`; it records each call, `trap` for a wasm trap,
## else the error, for `(host expect fatal TEXT)`.
fatal_js : Str
fatal_js = "window.testFatals = []; window.testFatal = (e) => testFatals.push(e instanceof WebAssembly.RuntimeError ? 'trap' : String(e))"

## The marks guard: an init script that answers a runner mark in the DOM (an attribute
## `data-spec-...` under `#app`, which only a runner that writes into the page makes) with an
## app update at once, a click on the first button under `#app`, while the mark is there. A
## runner that wrote marks between two round trips (BOINK_CONSOLIDATE LW1: an app update
## that came then put them in the render law's live DOM) then fails `expect-law` on every
## run, not only when an update happens to come at that time (tests/spec/specs/marks.scm).
## `Missing.on!` writes nothing, so the guard never acts.
marks_js : Str
marks_js = "new MutationObserver((rs) => { if (rs.some((r) => r.attributeName?.startsWith('data-spec') && r.target.hasAttribute(r.attributeName) && r.target.closest?.('#app'))) document.querySelector('#app button')?.click() }).observe(document, { subtree: true, attributes: true })"

## Wait until nothing can reply to the app (`testQuiet.wait`, tests/spec/quiet.js), at most
## `quiet_ms`; then fail with what was pending. The checks that read what all the updates
## so far left (the render law, the debug check's lines) run after it, so a reply on its
## way cannot come after them. The other checks do not wait: a spec reads a state while a
## real request is in flight on purpose (examples/search_l3/specs/search.scm: "searching...",
## `(host expect running 2)`), and their claims wait for the state they name.
quiet! = |page| {
	why = page.evaluate!("window.testQuiet ? testQuiet.wait(${quiet_ms.to_str()}) : 'the page has no quiet hook (tests/spec/quiet.js)'").map_err(Str.inspect)?
	if (why.is_empty()) Ok({}) else Err(why)
}

## The limit of `quiet!`, in ms: the replies of a test page take at most seconds (real
## timeouts of 0 ms, digests, fetches of serve.mjs: /slow takes 2 s); 10 s is OD1's.
quiet_ms : U64
quiet_ms = 10000

## The limit of the mount wait (`open!`), in ms: 6 times the 5 s that a page under load
## overran (LW1). A page that loaded with nothing pending fails at once.
mount_ms : U64
mount_ms = 30000

## The path of the URL `url` after its host, without a slash at the end: "" for the root.
path_of : Str -> Str
path_of = |url| {
	parts = url.split_on("/")
	rest = Str.join_with(parts.drop_first(3), "/").drop_suffix("/")
	if (rest.is_empty()) "" else "/${rest}"
}

## Run one spec on a fresh page: its verdict lines, whether every step passed, and
## whether it changed the viewport or the media preferences (`env`). `k` numbers the
## spec in this run (the init script of its store, `seed!`). `served_at`: `Named`, each app at
## `/NAME/` of the base URL (serve.mjs); `AtBase(PATH)`, the one app at the base URL, whose path
## is PATH (`--at-base`).
run! = |page, { base, served_at }, source, k| {
	spec = match Step.parse(source) {
		Ok(s) => s
		Err(problem) => return { ok: Bool.False, lines: ["error ${Scm.describe(problem)}"], env: Bool.False }
	}
	match Emit.skip(spec, Web) {
		Ok(line) => return { ok: Bool.True, lines: [line], env: Bool.False }
		Err(Runs) => {}
	}
	head = "test ${Emit.quote(spec.name)}"
	error = |pos, message| { ok: Bool.False, lines: [head, "error ${Scm.describe({ pos, message })}"], env: Bool.False }
	# The steps this runner does not run yet are refused there (`Step.refusal`), and on a
	# served page the steps of the test clock (`Step.page_refusal`), and the port steps beside
	# `(host resub)` (`Step.port_refusal`).
	refused = |spec0| {
		Step.page_refusal(spec0, Web)?
		Step.port_refusal(spec0, Web)
	}
	placed = match Step.for_host(spec, Web) {
		Ok(ps) =>
			match refused(spec) {
				Ok({}) => ps
				Err(problem) => return { ok: Bool.False, lines: [head, "error ${Scm.describe(problem)}"], env: Bool.False }
			}
		Err(problem) => return { ok: Bool.False, lines: [head, "error ${Scm.describe(problem)}"], env: Bool.False }
	}
	location = spec.setup.fold(
		Err(Keep),
		|acc, s| match s {
			InitialLocation(l) => Ok(l)
			_ => acc
		},
	)
	served = spec.setup.fold(
		Err(NoPage),
		|acc, s| match s {
			Page(p) => Ok(p)
			_ => acc
		},
	)
	# A served page as its server sends it; else the app's page on serve.mjs, with the test
	# clock, starting at `/` (or the spec's initial-location).
	(url, start) = match served {
		Ok(path) => ("${base}${path}", location)
		Err(NoPage) =>
			match app_page!(spec.setup, base, served_at) {
				Ok(app_url) => {
					# `(bare)`: the page without its stylesheets (serve.mjs's `bare`, BOINK_SPECS 6.11).
					bare = if (spec.setup.contains(Bare)) "&bare" else ""
					# The web host line `resub` needs its hook in the page (platforms/web/www/test-resub.js).
					resub = if (placed.any(|p| p.step == Host({ words: ["resub"], nth: Unique }))) "&resub" else ""
					# The port steps need their hooks in the page (platforms/web/www/test-ports.js).
					ports = if (placed.any(|p| Step.ported(p.step))) "&ports" else ""
					# The web host line `template` needs its hook in the page (platforms/web/www/test-template.js).
					template = if (
						placed.any(
							|p| match p.step {
								Host({ words: ["template", _, _, _], .. }) | Host({ words: ["static", _], .. }) => Bool.True
								_ => Bool.False
							},
						)
					) "&template" else ""
					# The HTTP stubs need their hook in the page (platforms/web/www/test-http.js).
					http = if (placed.any(|p| Step.stubbed(p.step))) "&http" else ""
					# The tape steps need their hook in the page (platforms/web/www/test-tape.js).
					tape = if (placed.any(|p| of_tape(p.step))) "&tape" else ""
					# The JS effect steps need their hook in the page (platforms/web/www/test-js.js).
					effects = if (placed.any(|p| Step.js_step(p.step))) "&js=${percent(staged_json(Step.leading_js_answers(placed)))}" else ""
					hooks = "${resub}${template}${ports}${http}${tape}${effects}"
					("${app_url}?manual-time${bare}${hooks}", Ok(start_path(served_at, location ?? "/")))
				}
				Err(why) => return error({ line: 1, column: 1 }, why)
			}
	}
	# A spec of the store: the page's store is the setup's before the first load (`seed!`).
	stored = spec.setup.keep_oks(
		|s|
			match s {
				Storage(item) => Ok(item)
				_ => Err(NotStorage)
			},
	)
	(store, page_url) =
		if stored.is_empty() and !placed.any(|p| of_store(p.step)) {
			(Err(NoStore), url)
		} else {
			match seed!(page, url, served_at, stored, k) {
				Ok(seeded) => (Ok(k), seeded)
				Err(why) => return error({ line: 1, column: 1 }, "the store was not seeded: ${why}")
			}
		}
	match open!(page, page_url, start) {
		Ok({}) => {}
		Err(why) => return error({ line: 1, column: 1 }, "the page did not open: ${why}")
	}
	match seeded!(page, store) {
		Ok({}) => {}
		Err(why) => return error({ line: 1, column: 1 }, "the store was not seeded: ${why}")
	}
	# The port calls get the spec's answers from now on (`answer-port`).
	if placed.any(|p| Step.ported(p.step)) {
		match install_ports!(page, "'the page has no port hooks (serve.mjs gives them to a page URL with ports)'") {
			Ok({}) => {}
			Err(why) => return error({ line: 1, column: 1 }, why)
		}
	}
	# The saves of the app are recorded from now on (`expect-saved`, `Missing.saves!`).
	saves = placed.any(|p| Step.name(p.step) == "expect-saved")
	if saves {
		match Missing.saves!(page) {
			Ok({}) => {}
			Err(why) => return error({ line: 1, column: 1 }, "the saves hook did not install: ${why}")
		}
	}
	# The files of the setup, which `files` and `drop` pick by name.
	files = spec.setup.keep_oks(
		|s|
			match s {
				File(f) => Ok(f)
				_ => Err(NotFile)
			},
	)
	# `failures`, `errors`: the task failures the task checks saw (`taskFailures`, `taskErrors`).
	var $st = { forward: 0.U64, env: Bool.False, base, served_at, url: page_url, start, store, failures: 0.U64, errors: 0.U64, saves, files, close: "none", pressed: Bool.False }
	var $lines = [head]
	var $failed = 0.U64
	var $n = 0.U64
	# The leading `answer-js` steps: their answers are in the page's URL already.
	var $staged = Step.leading_js_answers(placed).len()
	# `expect-react`'s window (docs/BOINK_SPECS.md 17): the check host's counters before the
	# last action step (the start first, the mount included); read only in a spec with a
	# checkpoint, so no other spec's page does more than its steps.
	checkpoints = placed.any(|p| Step.is_checkpoint(p.step))
	var $counted = Ok(React.zero)
	for p in placed {
		$n = $n + 1
		line = Emit.step(p.step)
		if $failed == 0 and checkpoints and Step.is_action(p.step) {
			$counted = react_counts!(page, Mark)
		}
		if $failed != 0 {
			$lines = $lines.append("skip ${$n.to_str()} ${line}")
		} else {
			# After an action, the clock takes the animations it started. A checkpoint's
			# `react` lines follow its verdict line.
			now_st = $st
			preset = $staged > 0
			if preset {
				$staged = $staged - 1
			}
			(done, said) = match p.step {
				AnswerJs(_) if preset => (Ok(now_st), [])
				ExpectReact(cp) =>
					match checkpoint!(page, $counted, cp) {
						Ok((Ok({}), ls)) => (Ok(now_st), ls)
						Ok((Err(why), ls)) => (Err(why), ls)
						Err(why) => (Err(why), [])
					}
				_ =>
					match step!(page, $st, p.step) {
						Ok(next) if !Step.is_check(p.step) => (sync!(page).map_ok(|_| next), [])
						other => (other, [])
					}
			}
			match done {
				Ok(next) => {
					$st = next
					$lines = $lines.append("ok ${$n.to_str()} ${line}").concat(said)
					# A reload starts the app again, and its counters from 0.
					if p.step == Reload {
						$counted = Ok(React.zero)
					}
				}
				Err(why) => {
					$failed = $n
					# One line: a Playwright message has newlines.
					reason = Str.join_with(why.split_on("\n").map(Str.trim).keep_if(|w| !w.is_empty()), " ")
					$lines = $lines.append("fail ${$n.to_str()} ${line} # ${Scm.describe({ pos: p.pos, message: reason })}").concat(said)
				}
			}
		}
	}
	total = placed.len().to_str()
	last = if ($failed == 0) "passed ${total} of ${total}" else "failed at step ${$failed.to_str()} of ${total}"
	{ ok: $failed == 0, lines: $lines.append(last), env: $st.env }
}

# ---------------------------------------------------------------- expect-react

## The check host's counters since the start (RT1a, docs/BOINK_SPECS.md 17.4): `stat_all(8 +
## k)`, k 0 hole and keys calls, 1 keys, 2 index passes, 3 await starts, 4 settles, 5
## updates, 6 live blocks (a gauge), 7 the DOM ops emitted (summed at each apply). The hole
## buckets: `Mark` (a window start) marks them (`stat_all(17)`) and gives none; `Read` (a
## checkpoint) gives the hole calls per bucket since the mark (`stat_all(16)`, `KIND READS\tN`
## lines). Neither touches the app's heap (static buffers of the check host). The web task
## layer (runtime.js) keeps no task counters.
react_counts! = |page, at| {
	got = page.evaluate!(counters_js(at)).map_err(Str.inspect)?
	(nums, rest) = match got.split_on("\n") {
		[first, .. as more] => (first.split_on(" ").keep_oks(U64.from_str), Str.join_with(more, "\n"))
		[] => ([], "")
	}
	names = ["calls", "keys", "ix", "awaits", "settles", "updates", "blocks", "writes"]
	if nums.len() != names.len() {
		return Err("the check host's counters are not ${names.len().to_str()} numbers: ${Emit.quote(got)}")
	}
	tasks = "the web task layer (runtime.js) keeps no task counters; awaits counts the await starts"
	Ok({
		kinds: List.map2(names, nums, |k, v| (k, v)),
		holes: Buckets(React.buckets(rest)),
		refused: [("starts", tasks), ("cancels", tasks), ("ends", tasks), ("running", tasks)],
	})
}

counters_js : [Mark, Read] -> Str
counters_js = |at| {
	buckets =
		match at {
			Mark => "x.stat_all(17); return n"
			Read => "const p = x.stat_all(16); const m = x.memory.buffer; return n + '\\n' + new TextDecoder().decode(new Uint8Array(m, p + 4, new DataView(m).getUint32(p, true)))"
		}
	"(() => { const x = app.exports; if (!x.stat_all) return 'no stat_all'; const n = [8, 9, 10, 11, 12, 13, 14, 15].map((k) => x.stat_all(k)).join(' '); ${buckets} })()"
}

## A checkpoint: the render law and the debug check (the broken promises), whose failure
## fails it, then the `react` lines of the counts since `counted` (read before the last
## action step). `Err`: the counters could not be read. As `expect-law`, it reads past what
## `expect-promise` and `expect-law-fail` claimed (`window.__specClaim`).
checkpoint! = |page, counted, cp| {
	base = counted.map_err(|why| "the counters before the last action step: ${why}")?
	quiet!(page)?
	now = react_counts!(page, Read)?
	got = page.evaluate!("(() => { const c = window.__specClaim ?? { promises: 0, law: false }; return (app.law.fails === 0 || c.law ? '' : JSON.stringify(app.law.first)) + '\\n' + app.promises.slice(c.promises).join(' | ') })()").map_err(Str.inspect)?
	(law, promises) = match got.split_on("\n") {
		[l, .. as ps] => (l, Str.join_with(ps, "\n"))
		[] => ("", "")
	}
	said = React.lines(cp, React.window(base, now), { law: law.is_empty(), check: Ok(promises.is_empty()) })
	result =
		if !promises.is_empty() {
			Err("promises: ${promises}")
		} else if !law.is_empty() {
			Err("the render law: ${law}")
		} else {
			Ok({})
		}
	Ok((result, said))
}

## Run `script` (a JavaScript function of the element) on the element a locator
## names: in page JavaScript for a CSS locator (`Missing.on_css!`: the page gets no
## numbers), else through Playwright's engines (`Missing.on!`).
on_loc! = |page, loc, script|
	match loc.by {
		Css(css) => Missing.on_css!(page, css, loc.nth, script)
		_ => Missing.on!(page, selector(loc), script)
	}

## Give the test clock the animations that started (`testClock.sync`), then wait
## for the events they sent (`testClock.settle`), when the page has the clock. It
## runs after every action, `advance` included.
sync! = |page| page.evaluate!("window.testClock ? (testClock.sync(), testClock.settle()) : ''").map_err(Str.inspect)

## Call the test clock (platforms/web/www/test-clock.js): `testClock.CALL`, as a string.
clock! = |page, call| {
	got = page.evaluate!("window.testClock ? 'ok ' + String(testClock.${call}) : 'none'").map_err(Str.inspect)?
	match got.split_on(" ") {
		["ok", n] => Ok(n)
		_ => Err("the page has no test clock (serve.mjs gives it to a page URL with manual-time)")
	}
}

## The URL of the app's page, with a slash at the end: the base URL itself with `--at-base`,
## else `/NAME/` of it (`app_of`, `served_name!`).
app_page! = |setup, base, served_at|
	match served_at {
		AtBase(_) => Ok("${base}/")
		Named => {
			# BOINK_PAGE_AS (NAME=SERVED ...): the build serves this app under another name.
			name = served_name!(app_of(setup)?)
			Ok("${base}/${name}/")
		}
	}

## The location a spec starts at: `location` of the app, under the base URL's path with
## `--at-base`.
start_path = |served_at, location|
	match served_at {
		AtBase(path) => "${path}${location}"
		Named => location
	}

## The app's name on the dev server: NAME for `DIR/NAME.roc` and `DIR/NAME/app.roc`, the
## spec's app of the html vocabulary
## (the server serves `build/OPT/NAME.wasm` at `/NAME/`).
app_of : List(Step.Setup) -> Try(Str, Str)
app_of = |setup| {
	path = match setup.fold(
		Err(NoApp),
		|acc, s| match s {
			App(a) if a.view == Html => Ok(a.path)
			_ => acc
		},
	) {
		Ok(p) => p
		Err(NoApp) => return Err("the web runner needs the app: (setup (app \"PATH.roc\")), or a served page: (setup (page \"/PATH\"))")
	}
	match path.split_on("/").drop_last(if (path.ends_with("/app.roc")) 1 else 0).last() {
		Ok(name) if !name.is_empty() => Ok(name.drop_suffix(".roc"))
		_ => Err("no app name in ${Emit.quote(path)}")
	}
}

## The name the build serves an app under: BOINK_PAGE_AS holds `NAME=SERVED` pairs, space apart.
served_name! = |name| {
	pairs = (Env.var_str!("BOINK_PAGE_AS") ?? "").split_on(" ")
	pairs.fold(
		name,
		|acc, kv| match kv.split_on("=") {
			[k, v] if k == name => v
			_ => acc
		},
	)
}

## Load the app's page and wait for the mount. The navigation ends when the page's
## document is there (Playwright's `commit`, within the page timeout); then the page
## waits for the state the steps need: the document loaded (`load`) and the app mounted.
## Until the mount ends, `window.app` is the `<div id="app">` (a named element), so the
## wait looks for `app.stats`. A page still loading (the document, the wasm's fetch and
## compile, a timer: `testQuiet.pending`) is waited for up to `mount_ms`; one that loaded
## with nothing pending and no app fails at once. Then set the location the spec starts at
## (no `popstate`: the native runner fires no `url` subscription at the start either),
## unless it is `Err(Keep)` (a served page keeps the URL it was opened at), or unless the app
## has moved the URL itself since the page opened: an app that starts the router and sends a
## command in `init!` (tests/spec/router/app.roc) runs it when its add-on has loaded, which
## may come before this step (a loaded machine), and the set would then undo the app's move
## (and its history state). The app's own URL wins, whichever comes first.
open! = |page, url, location| {
	page.navigate_with!({ url, wait_until: Commit }).map_err(Str.inspect)?
	mounted!(page, location)
}

## Wait for the mount (`open!`), which may wait for an add-on after the load (EV2: the pointer
## add-on of the first update; an `import()` is not one of the quiet hook's pending counts, so
## the page is given 500 ms with nothing pending); a page whose boot the hold keeps (test-hold.js, `testHold.held`)
## waits for the load only, until `release-boot` (BOINK_SPECS 6.18). A page whose `mount` ended in
## `onFatal` (`testFatals`; RD1a: an app with tasks without JSPI) is opened too.
mounted! = |page, location| {
	replace = match location {
		Ok(l) => "if (location.href === (performance.getEntriesByType('navigation')[0]?.name ?? location.href)) history.replaceState(null, '', ${js_str(l)}); "
		Err(Keep) => ""
	}
	limit = mount_ms.to_str()
	js = "(async () => { const q = window.testQuiet; if (!q) return 'the page has no quiet hook (tests/spec/quiet.js)'; const t0 = performance.now(); let idle = t0; for (;;) { const loaded = document.readyState === 'complete'; if (loaded && (window.app?.stats || window.testHold?.held || window.testFatals?.length)) break; const left = Object.entries(q.pending()).filter(([, v]) => v > 0).map(([k, v]) => k + ' ' + v); if (!loaded) left.unshift('the document ' + document.readyState); if (left.length > 0) idle = performance.now(); else if (performance.now() - idle >= 500) return 'the app did not mount: the page loaded, and nothing is pending'; if (performance.now() - t0 >= ${limit}) return 'the app did not mount in ' + (${limit} / 1000) + ' s; pending: ' + left.join(', '); await q.pause(10) } ${replace}return '' })()"
	why = page.evaluate!(js).map_err(Str.inspect)?
	if (why.is_empty()) Ok({}) else Err(why)
}

# ---------------------------------------------------------------- the store

## The steps that read the app's store or start it again.
of_store : Step -> Bool
of_store = |step|
	match step {
		Reload | ExpectStorage(_, _) | ExpectNoStorage(_) | StorageChanged(_) => Bool.True
		_ => Bool.False
	}

## Seed the page's store for spec `k` before its first load: a Playwright init script
## (`Missing.init_script!`: roc-playwright 0.15.1 has no `add_init_script!`).
## The script runs at each load of a page whose URL has `spec-store=K`; at the first it
## clears both stores, sets the setup's entries under the app's key prefix (`prefix_js`)
## and marks the session store, so a `reload` keeps what the app wrote. The scripts of
## earlier specs stay on the page, each held off by its own K. The result is the page's URL
## with the K.
seed! = |page, url, served_at, items, k| {
	n = k.to_str()
	sets = items.map(|i| "${if (i.area == Local) "localStorage" else "sessionStorage"}.setItem(p + ${js_str(i.key)}, ${js_str(i.value)}); ")
	source = "(() => { if (new URLSearchParams(location.search).get('spec-store') !== '${n}' || sessionStorage.getItem('spec-store') === '${n}') return; const p = ${prefix_js(served_at, "location.href")}; localStorage.clear(); sessionStorage.clear(); ${Str.join_with(sets, "")}sessionStorage.setItem('spec-store', '${n}') })()"
	Missing.init_script!(page, source)?
	Ok("${url}${if (url.contains("?")) "&" else "?"}spec-store=${n}")
}

## The app's key prefix in its store, a JS expression of the page URL `url` (a JS expression):
## runtime.js `storagePrefix` for a page that mounts `./app.wasm`, as serve.mjs's pages do (the
## path of the page's `app.wasm`, then ":"); with `--at-base`, the base URL's path (`/` at the
## root), then ":", as boink's boot gives it. The runner does not read the prefix from the
## page; a spec that seeds a value the app shows (stopwatch reload.scm, step 1) checks that
## the two agree.
prefix_js = |served_at, url|
	match served_at {
		AtBase(path) => js_str("${if (path.is_empty()) "/" else path}:")
		Named => "(new URL('app.wasm', ${url}).pathname + ':')"
	}

## The page has the store of its spec (the init script ran), when the spec has one.
seeded! = |page, store|
	match store {
		Err(NoStore) => Ok({})
		Ok(k) => {
			got = page.evaluate!("String(sessionStorage.getItem('spec-store'))").map_err(Str.inspect)?
			if (got == k.to_str()) Ok({}) else Err("its init script did not run (the mark is ${got})")
		}
	}

## The value of `key` in the app's local store (under its key prefix): `Ok(v)`, or
## `Err(Missing)`.
stored_value! = |page, st, key| {
	got = page.evaluate!("(() => { const v = localStorage.getItem(${prefix_js(st.served_at, js_str(st.url))} + ${js_str(key)}); return v === null ? 'none' : 'some ' + v })()").map_err(Str.inspect)?
	if (got.starts_with("some ")) Ok(Ok(got.drop_prefix("some "))) else Ok(Err(Missing))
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

## A boolean of a script.
bool_js : Bool -> Str
bool_js = |b| if (b) "true" else "false"

## A quoted string for a selector or a script.
js_str : Str -> Str
js_str = |s| {
	escaped = s.replace_each("\\", "\\\\").replace_each("\"", "\\\"").replace_each("\n", "\\n").replace_each("\r", "\\r").replace_each("\t", "\\t")
	"\"${escaped}\""
}

# ---------------------------------------------------------------- steps

## Run one step. The state is the history the runner made (`navigate`), so
## `back` and `forward` stay on the app's page, as on the native runner.
step! = |page, st, s|
	match s {
		# EV2: a pointer step with options, `context-click`, `long-press` and a `pointer-cancel` of
		# no capture are synthetic events (`Missing.pointer!`: a browser chooses no pointer id, and
		# the runner's context has no finger or pen); plain presses, moves and releases are the
		# real mouse (`mouse!`), a plain click and wheel Playwright's.
		Click(loc, o) if o != Step.ptr0 => Missing.pointer!(|js| on_loc!(page, loc, js), ptr_js("click", o, 0, 0)).map_ok(|_| st)
		Click(loc, _) => page.find(selector(loc)).click!().map_err(Str.inspect).map_ok(|_| st)
		DblClick(loc) => Missing.dblclick!(page, selector(loc)).map_ok(|_| st)
		Fill(loc, text) => page.find(selector(loc)).fill!(text).map_err(Str.inspect).map_ok(|_| st)
		Check(loc) => Missing.set_checked!(page, selector(loc), Bool.True).map_ok(|_| st)
		Uncheck(loc) => Missing.set_checked!(page, selector(loc), Bool.False).map_ok(|_| st)
		SelectOption(loc, want) => Missing.select_option!(page, selector(loc), want).map_ok(|_| st)
		# A press with a key option (row KE0) is a synthetic KeyboardEvent (Missing.key!);
		# any other press is Playwright's, with `Primary` as its `ControlOrMeta`.
		Press({ target, chord, code, composing, altgraph }) =>
			if code != "" or composing or altgraph {
				at = match target {
					Focused => Err(Focused)
					At(loc) => Ok(selector(loc))
				}
				key = Step.key_value(chord.key)
				init = "{ key: ${js_str(key)}, code: ${js_str(if (code == "") Step.key_code(key) else code)}, isComposing: ${bool_js(composing)}, modifierAltGraph: ${bool_js(altgraph)} }"
				mods = "{ primary: ${bool_js(chord.primary)}, ctrl: ${bool_js(chord.ctrl)}, alt: ${bool_js(chord.alt)}, shift: ${bool_js(chord.shift)}, meta: ${bool_js(chord.meta)} }"
				Missing.key!(page, at, init, mods).map_ok(|_| st)
			} else {
				(key, mods) = key_of(chord)?
				# A key that comes before the last scroll ends can be lost (test-clock.js, `rest`).
				_ = page.evaluate!("window.testClock ? testClock.rest() : ''").map_err(Str.inspect)?
				done = match target {
					Focused => Playwright.key_press_targetless!(page, key, mods)
					At(loc) => Playwright.key_press!(page, selector(loc), key, mods)
				}
				done.map_err(Str.inspect).map_ok(|_| st)
			}
		Focus(loc) => Missing.focus!(page, selector(loc)).map_ok(|_| st)
		Blur(loc) => Missing.blur!(page, selector(loc)).map_ok(|_| st)
		Submit(loc) => Missing.submit!(page, selector(loc)).map_ok(|_| st)
		# An in-app move, as a person makes it: a click on a link to the location, which
		# `router.js` takes as a push (the entry's index, then the event on `boink.nav`). Back
		# and Forward go along the browser's history and `router.js` reports each `pop` with its
		# entry's index and URL. An app with no router (nobody took the click) gets a plain `pushState`. The runner only counts the pages after the entry, so both stay
		# on the app's page as on the native runner (the entry index 0 is the app's first).
		Navigate(location) => {
			_ = page.evaluate!("(() => { const a = document.createElement('a'); a.href = ${js_str(location)}; a.addEventListener('click', () => a.remove()); document.addEventListener('click', (e) => { if (!e.defaultPrevented) { e.preventDefault(); history.pushState(null, '', a.href) } }, { once: true }); document.getElementById('app').append(a); a.click(); return '' })()").map_err(Str.inspect)?
			Ok({ ..st, forward: 0 })
		}
		Back => {
			at = page.evaluate!("String(history.state?.i ?? 0)").map_err(Str.inspect)?
			if at == "0" {
				Err("there is no page to go back to")
			} else {
				page.go_back!().map_err(Str.inspect)?
				Ok({ ..st, forward: st.forward + 1 })
			}
		}
		Forward =>
			if st.forward == 0 {
				Err("there is no page to go forward to")
			} else {
				page.go_forward!().map_err(Str.inspect)?
				Ok({ ..st, forward: st.forward - 1 })
			}
		PointerMove(loc, o) if o != Step.ptr0 => Missing.pointer!(|js| on_loc!(page, loc, js), ptr_js("move", o, 0, 0)).map_ok(|_| st)
		PointerMove(loc, _) => mouse!(page, st, loc, "mouseMoved")
		ContextClick(loc, o) => Missing.pointer!(|js| on_loc!(page, loc, js), ptr_js("menu", { ..o, button: Secondary }, 0, 0)).map_ok(|_| st)
		# A finger held `ms` on the element, then lifted (a tap under 500 ms clicks): the test clock
		# moves `ms`, as the native runner's virtual clock; a page with no clock waits `ms` of real
		# time, and 100 ms more for a long press (its timer may run late).
		LongPress(loc, ms) => {
			o = { ..Step.ptr0, kind: Touch }
			Missing.pointer!(|js| on_loc!(page, loc, js), ptr_js("hold", o, ms, 0))?
			_ = page.evaluate!("window.testClock ? (testClock.advance(${ms.to_str()}), '') : new Promise((done) => setTimeout(() => done(''), ${(if (ms >= 500) ms + 100 else ms).to_str()}))").map_err(Str.inspect)?
			Missing.pointer!(|js| on_loc!(page, loc, js), ptr_js("lift", o, ms, 0)).map_ok(|_| st)
		}
		# A cancel of the pointer, as the browser's loss of its capture: the element that took
		# the pointer releases it, and the release of the real mouse that holds it lets the
		# browser tell the loss (`lostpointercapture`; G7, pointer.js gives the element its
		# `pointercancel`). With no capture, a synthetic `pointercancel` at the element.
		PointerCancel(loc, o) => {
			id = if (o.id != 0) o.id else if (o.kind == Pen) 2 else if (o.kind == Touch) 3 else 1
			lost = page.evaluate!("(() => { const n = [...document.querySelectorAll('*')].find((n) => n.hasPointerCapture(${id.to_str()})); if (!n) return 'none'; n.releasePointerCapture(${id.to_str()}); return 'released' })()").map_err(Str.inspect)?
			if lost == "released" and st.pressed {
				mouse!(page, st, loc, "mouseReleased")
			} else {
				Missing.pointer!(|js| on_loc!(page, loc, js), ptr_js("cancel", o, 0, 0)).map_ok(|_| st)
			}
		}
		# A fresh start with the same store: the page's URL loaded again, the mount awaited,
		# then the location the page had. The init script does not seed again; the test
		# clock starts again at 0, and so does the runner's history.
		Reload => {
			at = page.evaluate!("location.pathname + location.search + location.hash").map_err(Str.inspect)?
			location = match st.start {
				Ok(_) => Ok(at)
				Err(Keep) => Err(Keep)
			}
			open!(page, st.url, location)?
			seeded!(page, st.store)?
			# The reloaded page has new port hooks (their sends and answers start again) and
			# new task failure lists.
			install_ports!(page, "'ok'")?
			if st.saves {
				Missing.saves!(page)?
			}
			Ok({ ..st, forward: 0, failures: 0, errors: 0 })
		}
		ExpectStorage(key, want) =>
			match stored_value!(page, st, key)? {
				Ok(got) if got == want => Ok(st)
				Ok(got) => Err("${Emit.quote(key)} is ${Emit.quote(got)}")
				Err(Missing) => Err("no ${Emit.quote(key)} in storage")
			}
		# Another tab's write, as the browser tells this page of it: the key changes in the local
		# store and a `storage` event of that area follows (the page's own writes fire none).
		StorageChanged({ key, value }) => {
			full = "${prefix_js(st.served_at, js_str(st.url))} + ${js_str(key)}"
			set =
				match value {
					Ok(v) => "localStorage.setItem(${full}, ${js_str(v)})"
					Err(Removed) => "localStorage.removeItem(${full})"
				}
			new_value =
				match value {
					Ok(v) => js_str(v)
					Err(Removed) => "null"
				}
			_ = page.evaluate!("(() => { ${set}; window.dispatchEvent(new StorageEvent('storage', { key: ${full}, newValue: ${new_value}, storageArea: localStorage })); return 'ok' })()").map_err(Str.inspect)?
			Ok(st)
		}
		ExpectNoStorage(key) =>
			match stored_value!(page, st, key)? {
				Ok(got) => Err("${Emit.quote(key)} is ${Emit.quote(got)}")
				Err(Missing) => Ok(st)
			}
		PointerDown(loc, o) if o != Step.ptr0 => Missing.pointer!(|js| on_loc!(page, loc, js), ptr_js("down", o, 0, 0)).map_ok(|_| st)
		PointerDown(loc, _) => mouse!(page, st, loc, "mousePressed")
		PointerUp(loc, o) if o != Step.ptr0 => Missing.pointer!(|js| on_loc!(page, loc, js), ptr_js("up", o, 0, 0)).map_ok(|_| st)
		PointerUp(loc, _) => mouse!(page, st, loc, "mouseReleased")
		# Picked files and saves (docs/BOINK_SPECS.md 6.17): the setup's files by name, set on a
		# file input as a user's pick (Playwright `setInputFiles`: `input` and `change`), or
		# dropped on the element (`Missing.drop!`); the app's saves through the saves hook.
		Files({ target, names }) => {
			picked = names.map_try(|n| st.files.find_first(|f| f.name == n).map_err(|_| "no file ${Emit.quote(n)} in the setup"))?
			payloads = picked.map(|f| { name: f.name, mime_type: f.mime, buffer: f.text.to_utf8() })
			page.set_input_files!(selector(target), Buffers(payloads)).map_err(Str.inspect).map_ok(|_| st)
		}
		Drop({ target, names }) => {
			picked = names.map_try(|n| st.files.find_first(|f| f.name == n).map_err(|_| "no file ${Emit.quote(n)} in the setup"))?
			list = Str.join_with(picked.map(|f| "[${js_str(f.name)}, ${js_str(f.mime)}, ${js_str(f.text)}]"), ", ")
			Missing.drop!(page, selector(target), "[${list}]").map_ok(|_| st)
		}
		ExpectSaved(name, want) => Missing.saved!(page, name, want).map_ok(|_| st)
		Drag({ target, from_x, from_y, to_x, to_y }) => {
			n = |d| Emit.dec(d)
			Missing.drag!(page, |script| on_loc!(page, target, script), n(from_x), n(from_y), n(to_x), n(to_y)).map_ok(|_| st)
		}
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
		# The location, after at most 2 s: a held Back is undone by router.js with a traversal of
		# its own (RT11), which ends after the step that went back. One read a try, 50 ms apart
		# (a promise in the page would not survive a page that navigates away meanwhile).
		ExpectLocation(want) => {
			var $got = page.evaluate!("location.pathname + location.search + location.hash").map_err(Str.inspect)?
			var $left = 40.U64
			while $left > 0 and $got != want {
				$left = $left - 1
				_ = Sleep.millis!(50)
				$got = page.evaluate!("location.pathname + location.search + location.hash").map_err(Str.inspect)?
			}
			if ($got == want) Ok(st) else Err("the location is ${Emit.quote($got)}")
		}
		# The tab's close (RT11): a `beforeunload` the page can cancel, as the browser sends it. A
		# mounted `<boink:leave>` cancels it (the browser would ask); the page stays either way.
		CloseWindow => {
			got = page.evaluate!("(() => { const e = new Event('beforeunload', { cancelable: true }); dispatchEvent(e); return e.defaultPrevented ? 'close' : 'none' })()").map_err(Str.inspect)?
			Ok({ ..st, close: got })
		}
		ExpectHeld(want) => if (st.close == want) Ok(st) else Err("the close is ${Emit.quote(st.close)}")
		ExpectTitle(want) => claim!(st, page.has_title(want))
		# Every match, as the native runner: `:nth` does not narrow a count.
		ExpectCount(loc, want) => claim!(st, page.find_all(all_of(loc.by)).has_count(want))
		TickInterval(period) => {
			n = clock!(page, "tick(${period.to_str()})")?
			if (n != "0") Ok(st) else Err("no interval of ${period.to_str()} ms is mounted")
		}
		# The Boink checks read the check host (runtime.js): engine state, not the DOM.
		# The lines and the law failure that `expect-promise` and `expect-law-fail` claimed
		# (`window.__specClaim`, in the page, so a `reload` starts it again) are not read again.
		ExpectLaw => {
			quiet!(page)?
			got = page.evaluate!("(() => { const c = window.__specClaim ?? { promises: 0, law: false }; const fresh = app.promises.slice(c.promises); return fresh.length > 0 ? 'promises: ' + fresh.join(' | ') : app.law.fails === 0 || c.law ? '' : JSON.stringify(app.law.first) })()").map_err(Str.inspect)?
			if (got.is_empty()) Ok(st) else Err("the render law: ${got}")
		}
		ExpectPromise(want) => {
			quiet!(page)?
			got = page.evaluate!("(() => { const c = (window.__specClaim ??= { promises: 0, law: false }); const fresh = app.promises.slice(c.promises); if (fresh.length === 1 && fresh[0] === ${js_str(want)}) { c.promises = app.promises.length; return '' } return fresh.length === 0 ? 'the debug check told no new line' : fresh.length === 1 ? 'the line is ' + JSON.stringify(fresh[0]) : fresh.length + ' new lines: ' + fresh.join(' | ') })()").map_err(Str.inspect)?
			if (got.is_empty()) Ok(st) else Err(got)
		}
		# The canonical HTML of the static render (`want`) and of the live DOM (`got`) at the
		# law's first failure, cut to where they differ, widened to whole tags and text runs.
		ExpectLawFail(want) => {
			quiet!(page)?
			got = page.evaluate!("(() => { const c = (window.__specClaim ??= { promises: 0, law: false }); if (app.law.fails === 0) return 'the render law holds (' + app.law.checks + ' checks)'; const w = app.law.first.want, g = app.law.first.got; let i = 0; while (i < w.length && i < g.length && w[i] === g[i]) i++; while (i > 0 && w[i - 1] !== '>') i--; let j = 0; while (j < w.length - i && j < g.length - i && w[w.length - 1 - j] === g[g.length - 1 - j]) j++; while (j > 0 && w[w.length - j] !== '<') j--; const t = 'render ' + w.slice(i, w.length - j) + ', live DOM ' + g.slice(i, g.length - j); if (t === ${js_str(want)}) { c.law = true; return '' } return 'the first failure is ' + JSON.stringify(t) })()").map_err(Str.inspect)?
			if (got.is_empty()) Ok(st) else Err(got)
		}
		ExpectCalls(want) => stat!(page, st, "app.stats.calls", want)
		ExpectWrites(want) => stat!(page, st, "app.stats.ops", want)
		ExpectBlocks(want) => stat!(page, st, "app.liveBlocks()", want)
		ExpectSubs(want) => stat!(page, st, "app.subs()", want)
		# The ports, through the page's port hooks (test-ports.js), as the native runner's.
		EmitPort({ port, json }) => {
			n = page.evaluate!("String(testPorts.emit(app, ${js_str(port)}, ${js_str(json)}))").map_err(Str.inspect)?
			if (n != "0") Ok(st) else Err("nothing listens to port ${Emit.quote(port)}")
		}
		AnswerPort({ occurrence, answer }) => {
			(how, text) = match answer {
				Reply(j) => ("reply", j)
				Throw(m) => ("throw", m)
				TooLarge => ("too-large", "")
				Timeout => ("timeout", "")
			}
			_ = page.evaluate!("testPorts.answer(${occurrence.to_str()}, '${how}', ${js_str(text)})").map_err(Str.inspect)?
			Ok(st)
		}
		ExpectPortSent({ port, index, json }) => {
			got = page.evaluate!("testPorts.sent(${js_str(port)}, ${index.to_str()})").map_err(Str.inspect)?
			match got.split_first(" ") {
				Ok({ before: "ok", after }) if after == json => Ok(st)
				Ok({ before: "ok", after }) => Err("send ${index.to_str()} on ${Emit.quote(port)} is ${Emit.quote(after)}")
				Ok({ before: _, after }) => Err("${after} send(s) on ${Emit.quote(port)}")
				Err(_) => Err(got)
			}
		}
		# JS effects, through the page's hook (test-js.js), as the native runner's.
		AnswerJs({ name, answer }) => {
			(how, text) = answer_parts(answer)
			_ = js_hook!(page, "answer(${js_str(name)}, '${how}', ${js_str(text)})")?
			Ok(st)
		}
		EmitJs({ name, event }) => {
			(how, text) = match event {
				Value(json) => ("value", json)
				End => ("end", "")
				Fail(json) => ("fail", json)
			}
			why = js_hook!(page, "emit(${js_str(name)}, '${how}', ${js_str(text)})")?
			if (why == "") Ok(st) else Err(why)
		}
		ExpectJsCall({ name, index, json }) => {
			got = js_hook!(page, "call(${js_str(name)}, ${index.to_str()})")?
			match got.split_first(" ") {
				Ok({ before: "ok", after }) if Step.same_json(after, json) => Ok(st)
				Ok({ before: "ok", after }) => Err("call ${index.to_str()} of ${Emit.quote(name)} has ${Emit.quote(after)}")
				Ok({ before: _, after }) => Err("${after} call(s) of ${Emit.quote(name)}")
				Err(_) => Err(got)
			}
		}
		ExpectJsListening({ name, count }) => {
			got = js_hook!(page, "listening(${js_str(name)}, ${count.to_str()})")?
			if (got == count.to_str()) Ok(st) else Err("${got} stream(s) of ${Emit.quote(name)}")
		}
		# The task failures since the last task check: none, or exactly the one named.
		ExpectNoTaskErrors => task_check!(page, st, Err(NoText))
		ExpectTaskError(want) => task_check!(page, st, Ok(want))
		MarkNode(loc, name) => Missing.mark!(page, selector(loc), name).map_ok(|_| st)
		ExpectSameNode(loc, name) => Missing.same!(page, selector(loc), name).map_ok(|_| st)
		Advance(ms) => clock!(page, "advance(${ms.to_str()})").map_ok(|_| st)
		Wait(ms) => {
			_ = Sleep.millis!(ms)
			Ok(st)
		}
		# Repeat the check until it holds. With the test clock, the clock moves between two
		# tries as the Blitz harness's animation clock in its `until`: frames of 16 ms
		# while a frame callback is pending, else with the real time, at most `ms` ms in all
		# (`testClock.follow`); then one more try. Without it, every 50 ms of real time.
		Until({ ms, check }) => {
			follows = clock!(page, "follow(${ms.to_str()})").is_ok()
			# A bound on the tries either way (the clock's time ends a follow first).
			var $left = if (follows) ms / 16 + 64 else ms / 50 + 1
			var $last = Err("no try")
			var $more = Bool.True
			while $left > 0 and $more {
				$left = $left - 1
				$last = step!(page, st, check)
				match $last {
					Ok(_) => break
					Err(_) => {}
				}
				if follows {
					$more = clock!(page, "followStep()") == Ok("true")
				}
				_ = Sleep.millis!(if (follows) 16 else 50)
			}
			# The clock's time is spent: one more try, as the Blitz harness.
			if !$more {
				$last = step!(page, st, check)
			}
			match $last {
				Ok(next) => Ok(next)
				Err(why) => Err(if (follows) "after ${ms.to_str()} ms: ${why}" else why)
			}
		}
		# The typed parity checks (docs/BOINK_SPECS.md 6.5): the test clock, the check host
		# and the page's computed style and boxes.
		ExpectCss({ target, prop, value }) => {
			got = on_loc!(page, target, "(el) => getComputedStyle(el).getPropertyValue(${js_str(prop)})")?
			if (got == value) Ok(st) else Err("${prop} is ${Emit.quote(got)}")
		}
		ExpectAnimating(want) => {
			got = clock!(page, "animating()")?
			if (got == (if (want) "true" else "false")) Ok(st) else Err("animating is ${got}")
		}
		ExpectAnimations({ target, count, subtree }) => {
			got = on_loc!(page, target, "(el) => el.getAnimations({ subtree: ${if (subtree) "true" else "false"} }).length")?
			if (got == count.to_str()) Ok(st) else Err("${got} animation(s)")
		}
		ExpectKeyframes(want) => stat!(page, st, "app.keyframes()", want)
		ExpectFrames(want) => {
			got = clock!(page, "frames")?
			if (got == want.to_str()) Ok(st) else Err("${got} frame callback(s) ran")
		}
		# The offsets rest after a smooth scroll or a wheel in real time, so the check waits
		# for them up to the page timeout, as a claim does.
		ExpectScroll({ x, y }) => {
			var $tries = 100.U64
			var $last = Err("no try")
			while $tries > 0 {
				$tries = $tries - 1
				got = page.evaluate!("(Math.round(scrollX * 1000) / 1000) + ' ' + (Math.round(scrollY * 1000) / 1000)").map_err(Str.inspect)?
				$last = if (near_all(got, [x, y])) Ok(st) else Err("the scroll offsets are ${got}")
				match $last {
					Ok(_) => break
					Err(_) => {}
				}
				_ = Sleep.millis!(50)
			}
			$last
		}
		# The `aria-live` region of `router.js` (outside the app's root, so no locator reaches it):
		# its text is set a frame after the route change, so it is waited for.
		Host({ words: ["expect", "live", want], .. }) => {
			var $tries = 100.U64
			var $last = Err("no try")
			while $tries > 0 {
				$tries = $tries - 1
				got = page.evaluate!("document.querySelector('[aria-live]')?.textContent ?? ''").map_err(Str.inspect)?
				$last = if (got == want) Ok(st) else Err("the live region says ${Emit.quote(got)}")
				match $last {
					Ok(_) => break
					Err(_) => {}
				}
				_ = Sleep.millis!(50)
			}
			$last
		}
		ExpectEntry(target, want) => {
			text = page.find(selector(target)).text!().map_err(Str.inspect)?
			if (text.split_on(", ").contains(want)) Ok(st) else Err("no such entry in ${Emit.quote(text)}")
		}
		# A lazy each (WN3, runtime.js): the box scrolls so that place FIRST is at its top, and the rows
		# in view are COUNT; `expect-range` reads the rows in view.
		Scroll({ target, first, count }) => {
			got = on_loc!(page, target, "(el) => { const s = app.lazy(el, ${first.to_str()}); return s ? [s.va, s.vb + 1].join(' ') : 'none' }")?
			match got.split_on(" ").map(|v| U64.from_str(v) ?? 0) {
				[a, e] if got != "none" =>
					if (a == first and e == a + count) Ok(st) else Err("the box shows ${a.to_str()} to ${e.to_str()}, not ${first.to_str()} to ${(first + count).to_str()}")
				_ => Err("no lazy each in the element (${got})")
			}
		}
		ExpectRange({ target, start, end, len }) => {
			got = on_loc!(page, target, "(el) => { const s = app.lazy(el); return s ? (s.len ? [s.va, s.vb + 1, s.len] : [0, 0, 0]).join(' ') : 'none' }")?
			if (got == "${start.to_str()} ${end.to_str()} ${len.to_str()}") Ok(st) else Err("the rows in view are ${got}")
		}
		ExpectRect({ target, x, y, width, height }) => {
			got = on_loc!(page, target, "(el) => { const r = el.getBoundingClientRect(); return [r.x, r.y, r.width, r.height].map((v) => Math.round(v * 1000) / 1000).join(' ') }")?
			if (near_all(got, [x, y, width, height])) Ok(st) else Err("the rect is ${got}")
		}
		# The viewport and the media preferences: Playwright calls roc-playwright has no
		# function for (`Missing.call!`).
		Size({ width, height, scale }) =>
			if scale != 1 {
				Err("the web runner sets no device scale (a Playwright context option)")
			} else {
				Missing.viewport!(page, width, height).map_ok(|_| { ..st, env: Bool.True })
			}
		Scheme(sc) => {
			v = if (sc == Dark) "dark" else "light"
			Missing.media!(page, "colorScheme", v, "(prefers-color-scheme: ${v})").map_ok(|_| { ..st, env: Bool.True })
		}
		Motion(m) => {
			v = if (m == Reduce) "reduce" else "no-preference"
			Missing.media!(page, "reducedMotion", v, "(prefers-reduced-motion: ${v})").map_ok(|_| { ..st, env: Bool.True })
		}
		Wheel(loc, dy, o) if o != Step.ptr0 => Missing.pointer!(|js| on_loc!(page, loc, js), ptr_js("wheel", o, 0, dy)).map_ok(|_| st)
		Wheel(loc, dy, _) => Missing.wheel!(page, |script| on_loc!(page, loc, script), dy).map_ok(|_| st)
		# The served-page checks (docs/BOINK_SPECS.md 6.6): a GET of the URL each, outside
		# the browser, so the response is the server's own (no cache, no redirect followed).
		ExpectStatus({ url, status }) => {
			r = get!(st.base, url)?
			got = r.status().to_u64()
			if (got == status) Ok(st) else Err("the status is ${got.to_str()}")
		}
		# A header's value, its name in any case; a header sent more than once is its values
		# joined with ", " (RFC 9110 5.3).
		ExpectHeader({ url, name, value }) => {
			r = get!(st.base, url)?
			values = r.headers().keep_if(|h| h.name.caseless_ascii_equals(name)).map(|h| h.value)
			got = Str.join_with(values, ", ")
			if values.is_empty() {
				Err("the response has no ${name} header")
			} else if got == value {
				Ok(st)
			} else {
				Err("${name} is ${Emit.quote(got)}")
			}
		}
		ExpectBodyHas({ url, text }) => {
			body = Str.from_utf8_lossy(get!(st.base, url)?.body())
			if (body.contains(text)) Ok(st) else Err("the body (${body.count_utf8_bytes().to_str()} B) has no ${Emit.quote(text)}")
		}
		ExpectBodyLacks({ url, text }) => {
			body = Str.from_utf8_lossy(get!(st.base, url)?.body())
			if (body.contains(text)) Err("the body has ${Emit.quote(text)}") else Ok(st)
		}
		# The runtime adopted the server's nodes: `app.hydration.hydrated`, and every element
		# under `#app` is the one the page's test hook kept before the mount, in order
		# (`window.serverNodes`, set by a check-flavor page script, as examples/hydrate_l3's).
		ExpectHydrated => {
			why = page.evaluate!(hydrated_js).map_err(Str.inspect)?
			if (why.is_empty()) Ok(st) else Err(why)
		}
		# The runtime adopted the server's nodes (`app.hydration.hydrated`), with no test hook
		# read, so a release page (no `window.serverNodes`) is checked too (DP2).
		ExpectAdopted => {
			why = page.evaluate!(adopted_js).map_err(Str.inspect)?
			if (why.is_empty()) Ok(st) else Err(why)
		}
		# The web host lines (`Step.web_host`): the test hooks parity.mjs had.
		Host({ words: ["resub"], .. }) => {
			got = page.evaluate!("window.testResub ? testResub.run(app) : 'the page has no resub hook (serve.mjs gives it to a page URL with resub)'").map_err(Str.inspect)?
			if (got == "ok") Ok(st) else Err("resub: ${got}")
		}
		# Record and play of a tape (core `Tape`, test-tape.js). `save` and `play` name the file
		# `.tmp/NAME.tape`. `advance` runs N frames MS apart, one turn each.
		Host({ words: ["tape", "record"], .. }) => {
			tape!(page, "(async () => { const end = performance.now() + 10000; while (!testTape.started()) { if (performance.now() > end) return 'the loop did not start in 10 s'; testClock.advance(0); await new Promise((r) => testClock.realTimeout(r, 5)) } return testTape.record() })()")?
			Ok(st)
		}
		Host({ words: ["tape", "advance", n, ms], .. }) => tape!(page, "(() => { for (let i = 0; i < ${n}; i++) testClock.advance(${ms}); return '' })()").map_ok(|_| st)
		Host({ words: ["tape", "save", name], .. }) => {
			hex = page.evaluate!("window.testTape ? testTape.save() : ''").map_err(Str.inspect)?
			if hex.is_empty() {
				Err("nothing was recorded")
			} else {
				Path.write_bytes!(Path.unix(tape_file(name)), of_hex(hex)).map_err(|e| "cannot write ${tape_file(name)}: ${Str.inspect(e)}").map_ok(|_| st)
			}
		}
		Host({ words: ["tape", "play", name], .. }) => play!(page, st, name, "16")
		Host({ words: ["tape", "play", name, ms], .. }) => play!(page, st, name, ms)
		Host({ words: ["expect", "tape-turns", n], .. }) => counted!(page, st, "tape", ["turns"], "turns", |_| "testTape.turns()", n, Bool.False)
		# The template reader (TR1): markup and ref paths through runtime.js `build` and the ref
		# walk, by the page's hook (test-template.js); its dump of the clone, or `error: ...`.
		Host({ words: ["template", markup, refs, want], .. }) => {
			got = page.evaluate!("window.testTemplate ? testTemplate.run(app, ${js_str(markup)}, ${js_str(refs)}) : 'the page has no template hook (serve.mjs gives it to a page URL with template)'").map_err(Str.inspect)?
			if (got == want) Ok(st) else Err("template: ${Emit.quote(got)}")
		}
		# The static render that the law reads (XS1 h): `static` sets it, `expect static` reads `window.__ran`.
		Host({ words: ["static", html], .. }) => {
			got = page.evaluate!("window.testTemplate ? testTemplate.static(${js_str(html)}) : 'the page has no template hook (serve.mjs gives it to a page URL with template)'").map_err(Str.inspect)?
			if (got == "ok") Ok(st) else Err("static: ${got}")
		}
		Host({ words: ["expect", "static", want], .. }) => {
			got = page.evaluate!("window.testTemplate ? testTemplate.ran() : 'no hook'").map_err(Str.inspect)?
			if (got == want) Ok(st) else Err("a handler of the static render ran: window.__ran is ${Emit.quote(got)}")
		}
		# The task layer's line of the Blitz and DVUI hosts: the tasks that run now.
		Host({ words: ["expect", "running", n], .. }) => stat!(page, st, "app.tasks()", U64.from_str(n) ?? 0)
		# The Web Locks the origin holds (`io.exclusive!`, ST10): their names, each without the app's prefix
		# (up to its last colon), comma-joined; a name with no prefix shows as `unprefixed NAME`.
		# The frame counters of the check host (hostlib/framestats.zig): `stat_all(18 + k)`.
		# The reset zeroes the state list counters (`stat_list(100)`) and the boundary copies too.
		Host({ words: ["frame-stats", "reset"], .. }) => {
			_ = page.evaluate!("(async () => { app.exports.stat_all(100); app.exports.stat_list(100); (await import(new URL('game.js', performance.getEntriesByType('navigation')[0].name).href)).copies.fill(0); return '' })()").map_err(Str.inspect)?
			Ok(st)
		}
		Host({ words: ["expect", "frame-stats", name, n], .. }) => frames!(page, st, name, n, Bool.False)
		Host({ words: ["expect", "frame-stats", name, "max", n], .. }) => frames!(page, st, name, n, Bool.True)
		# perf-010 T5: the heap parts of the model after each turn (`stat_list`, framestats.Watch).
		Host({ words: ["expect", "state-lists", name, n], .. }) => counted!(page, st, "state-lists", ["watched", "moved", "shared", "turns"], name, |k| "app.exports.stat_list(${k.to_str()})", n, Bool.False)
		Host({ words: ["expect", "state-lists", name, "max", n], .. }) => counted!(page, st, "state-lists", ["watched", "moved", "shared", "turns"], name, |k| "app.exports.stat_list(${k.to_str()})", n, Bool.True)
		# perf-010 T7: the bytes at the frame boundary (game.js `copies`).
		Host({ words: ["expect", "copies", name, n], .. }) => counted!(page, st, "copies", copy_names, name, |k| "(await import(new URL('game.js', performance.getEntriesByType('navigation')[0].name).href)).copies[${k.to_str()}]", n, Bool.False)
		Host({ words: ["expect", "copies", name, "max", n], .. }) => counted!(page, st, "copies", copy_names, name, |k| "(await import(new URL('game.js', performance.getEntriesByType('navigation')[0].name).href)).copies[${k.to_str()}]", n, Bool.True)
		# perf-010 T4: the steps of the services and the most Roc allocations and bytes of one
		# step, since the reset (jobs.js `jobStats`, from the service workers' `stat_allocs`).
		Host({ words: ["service-stats", "reset"], .. }) => {
			_ = page.evaluate!("(async () => { (await import(new URL('jobs.js', performance.getEntriesByType('navigation')[0].name).href)).jobStats(true); return '' })()").map_err(Str.inspect)?
			Ok(st)
		}
		Host({ words: ["expect", "service-stats", name, n], .. }) => counted!(page, st, "service-stats", ["steps", "allocs", "bytes", "services"], name, |k| "(await import(new URL('jobs.js', performance.getEntriesByType('navigation')[0].name).href)).jobStats()[${js_str(service_fields.get(k) ?? "")}]", n, Bool.False)
		Host({ words: ["expect", "service-stats", name, "max", n], .. }) => counted!(page, st, "service-stats", ["steps", "allocs", "bytes", "services"], name, |k| "(await import(new URL('jobs.js', performance.getEntriesByType('navigation')[0].name).href)).jobStats()[${js_str(service_fields.get(k) ?? "")}]", n, Bool.True)
		Host({ words: ["expect", "locks", want], .. }) => {
			got = page.evaluate!("navigator.locks.query().then((q) => q.held.map((l) => (l.name.includes(':') ? l.name.slice(l.name.lastIndexOf(':') + 1) : 'unprefixed ' + l.name)).join(','))").map_err(Str.inspect)?
			if (got == want) Ok(st) else Err("held locks: ${Emit.quote(got)}")
		}
		# The restarts after a trap (KT6): their count, and the calls of `onFatal`.
		Host({ words: ["expect", "restarts", n], .. }) => stat!(page, st, "app.restarts", U64.from_str(n) ?? 0)
		Host({ words: ["expect", "fatal", want], .. }) => {
			got = page.evaluate!("(window.testFatals ?? ['no onFatal hook']).join(',')").map_err(Str.inspect)?
			if (got == want) Ok(st) else Err("onFatal calls: ${Emit.quote(got)}")
		}
		# JSPI in the page (RD1a): `absent` in a page whose URL has `nojspi` (test-nojspi.js).
		Host({ words: ["expect", "jspi", want], .. }) => {
			got = page.evaluate!("typeof WebAssembly.Suspending === 'function' && typeof WebAssembly.promising === 'function' ? 'present' : 'absent'").map_err(Str.inspect)?
			if (got == want) Ok(st) else Err("JSPI is ${got}")
		}
		# The field lines of the Blitz harness (JF1). `type`: as the harness, a click unless the
		# field has the focus (a click puts the caret where a user's does; a script focus puts
		# it at the start), then Playwright's `type`, a key press per character; `clipboard`:
		# what Ctrl+V pastes; `expect selection`: the field's selection in characters (code
		# points, as the harness counts them).
		Host({ words: ["type", css, text], nth }) => {
			loc = { by: Css(css), nth }
			if on_loc!(page, loc, "(el) => document.activeElement === el")? != "true" {
				page.find(selector(loc)).click!().map_err(Str.inspect)?
			}
			Playwright.key_type!(page, selector(loc), text).map_err(Str.inspect).map_ok(|_| st)
		}
		# EV2, the web lines of tests/spec/specs/pointer_web.scm. `touch-drag`: a real finger
		# (`Input.dispatchTouchEvent`) from the middle of one element to the middle of another;
		# `click-now`: `el.click()` of each element of a `|`-separated list in one task (a `!`
		# first: code of the page prevents its click), then the text of an element at once, in
		# the same task; `wheel-lines`: a synthetic wheel turn of N lines (`deltaMode` 1).
		Host({ words: ["touch-drag", from, to], .. }) => {
			mid = "(el) => { el.scrollIntoView({ block: 'nearest', inline: 'nearest' }); const r = el.getBoundingClientRect(); return '{\"x\":' + (r.left + r.width / 2) + ',\"y\":' + (r.top + r.height / 2) + '}' }"
			a = on_loc!(page, { by: Css(from), nth: Unique }, mid)?
			b = on_loc!(page, { by: Css(to), nth: Unique }, mid)?
			touch = |kind, pts| "[\"Input.dispatchTouchEvent\",{\"type\":\"${kind}\",\"touchPoints\":[${pts}]}]"
			cdp!(st, ["input", "[${touch("touchStart", a)},${touch("touchMove", b)},${touch("touchEnd", "")}]"]).map_ok(|_| st)
		}
		Host({ words: ["click-now", list, css, want], .. }) => {
			clicks = Str.join_with(list.split_on("|").map(|q| if (q.starts_with("!")) "{ const el = find(${js_str(q.drop_prefix("!"))}); el.addEventListener('click', (e) => e.preventDefault(), { once: true }); el.click() }" else "find(${js_str(q)}).click();"), " ")
			got = page.evaluate!("(() => { const find = (q) => { const el = document.querySelector('#app').querySelector(q); if (!el) throw new Error('no element matches ' + q); return el }; try { ${clicks} return find(${js_str(css)}).textContent } catch (e) { return 'E' + e.message } })()").map_err(Str.inspect)?
			if (got == want) Ok(st) else Err("the text at once is ${Emit.quote(got)}")
		}
		Host({ words: ["wheel-lines", css, n], nth }) => {
			why = on_loc!(page, { by: Css(css), nth }, "(el) => { const r = el.getBoundingClientRect(); el.dispatchEvent(new WheelEvent('wheel', { bubbles: true, cancelable: true, composed: true, clientX: r.left + r.width / 2, clientY: r.top + r.height / 2, deltaY: ${n}, deltaMode: 1 })); return '' }")?
			if (why.is_empty()) Ok(st) else Err(why)
		}
		# F1, the router specs (tests/spec/specs/router.scm, router_transitions.scm).
		Host({ words: ["watch-rejections"], .. }) => {
			_ = page.evaluate!("(() => { window.testRejections = []; addEventListener('unhandledrejection', (e) => window.testRejections.push(String(e.reason))); return '' })()").map_err(Str.inspect)?
			Ok(st)
		}
		Host({ words: ["expect-rejections", want], .. }) => {
			# An unhandled rejection is reported in a task after the one that rejected: wait for it.
			got = page.evaluate!("new Promise((ok) => (window.testClock?.realTimeout ?? setTimeout)(ok, 500)).then(() => window.testRejections ? window.testRejections.length + '|' + window.testRejections.join(' ; ') : 'none')").map_err(Str.inspect)?
			if got == "none" {
				Err("no rejection watch (host watch-rejections first)")
			} else {
				count = U64.from_str(got.split_on("|").first() ?? "") ?? 0
				ok = if (want == "some") count > 0 else count == (U64.from_str(want) ?? 0)
				if (ok) Ok(st) else Err("unhandled rejections: ${got}, expected ${want}")
			}
		}
		Host({ words: ["back-fast", n], .. }) => {
			_ = page.evaluate!("new Promise((ok) => { for (let i = 0; i < ${n}; i++) history.back(); (window.testClock?.realTimeout ?? setTimeout)(() => ok('x'), 300) })").map_err(Str.inspect)?
			Ok({ ..st, forward: st.forward + (U64.from_str(n) ?? 0) })
		}
		Host({ words: ["smooth"], .. }) => {
			_ = page.evaluate!("(() => { document.documentElement.style.scrollBehavior = 'smooth'; return '' })()").map_err(Str.inspect)?
			Ok(st)
		}
		Host({ words: ["click-smooth", css, y], .. }) => {
			got = on_loc!(page, { by: Css(css), nth: Unique }, "(el) => { el.click(); return scrollY >= ${y} ? 'the page is at ' + scrollY + ' at once' : '' }")?
			if (got.is_empty()) Ok(st) else Err(got)
		}
		Host({ words: ["scroll-to", css, x, y], .. }) => {
			why = on_loc!(page, { by: Css(css), nth: Unique }, "(el) => { el.scrollTo({ left: ${x}, top: ${y}, behavior: 'instant' }); return '' }")?
			if (why.is_empty()) Ok(st) else Err(why)
		}
		Host({ words: ["hide", css], .. }) => {
			why = on_loc!(page, { by: Css(css), nth: Unique }, "(el) => { el.style.display = 'none'; return '' }")?
			if (why.is_empty()) Ok(st) else Err(why)
		}
		Host({ words: ["show", css], .. }) => {
			why = on_loc!(page, { by: Css(css), nth: Unique }, "(el) => { el.style.display = ''; return '' }")?
			if (why.is_empty()) Ok(st) else Err(why)
		}
		Host({ words: ["break-scroll"], .. }) => {
			_ = page.evaluate!("(() => { window.scrollTo = () => { throw new Error('boink test: scrollTo') }; return '' })()").map_err(Str.inspect)?
			Ok(st)
		}
		Host({ words: ["set-hash", fragment], .. }) => {
			_ = page.evaluate!("(() => { location.hash = ${js_str(fragment)}; return '' })()").map_err(Str.inspect)?
			Ok(st)
		}
		Host({ words: ["clipboard", text], .. }) => {
			got = page.evaluate!("navigator.clipboard ? navigator.clipboard.writeText(${js_str(text)}).then(() => 'ok', (e) => String(e)) : 'the page has no clipboard (not a secure context)'").map_err(Str.inspect)?
			if (got == "ok") Ok(st) else Err("clipboard: ${got}")
		}
		Host({ words: ["expect", "selection", css, a, z], nth }) => {
			got = on_loc!(page, { by: Css(css), nth }, "(el) => { if (typeof el.selectionStart !== 'number') return 'none'; const n = (i) => [...el.value.slice(0, i)].length; return n(el.selectionStart) + ' ' + n(el.selectionEnd) }")?
			if (got == "${a} ${z}") Ok(st) else if (got == "none") Err("${css} is not a text field") else Err("selection of ${css}: ${got}, expected ${a} ${z}")
		}
		# The boot hold (BOINK_SPECS 6.18, JF3; platforms/web/www/test-hold.js): `release-boot` lets
		# the held runtime start and waits for the mount; `page-script NAME` runs the page's
		# `pageScripts[NAME]` (it changes the server's nodes); `expect-repairs N` and `expect-log
		# TEXT` read the page's console lines (the check host's repair lines of hydration, M7).
		Host({ words: ["release-boot"], .. }) => {
			got = page.evaluate!("window.testHold ? testHold.release() : 'the page has no boot hold (serve.mjs gives it to a page URL with hold)'").map_err(Str.inspect)?
			if (got != "ok") Err("release-boot: ${got}") else mounted!(page, Err(Keep)).map_ok(|_| st)
		}
		Host({ words: ["page-script", name], .. }) => {
			got = page.evaluate!("(() => { const f = window.pageScripts?.[${js_str(name)}]; if (!f) return 'the page has no script ' + ${js_str(name)} + ' (window.pageScripts)'; f(); return 'ok' })()").map_err(Str.inspect)?
			if (got == "ok") Ok(st) else Err(got)
		}
		Host({ words: ["expect-repairs", n], .. }) => {
			got = page.evaluate!("window.testHold ? String(testHold.lines.reduce((k, l) => k + (/^boink: hydration repaired \\u2026and (\\d+) more$/.test(l) ? +RegExp.$1 : l.startsWith('boink: hydration repaired ') ? 1 : 0), 0)) : 'none'").map_err(Str.inspect)?
			if (got == n) Ok(st) else if (got == "none") Err("the page has no boot hold (serve.mjs gives it to a page URL with hold)") else Err("${got} repairs, expected ${n}")
		}
		Host({ words: ["expect-log", text], .. }) => {
			got = page.evaluate!("window.testHold ? (testHold.lines.includes(${js_str(text)}) ? 'ok' : JSON.stringify(testHold.lines.filter((l) => l.startsWith('boink: ')))) : 'none'").map_err(Str.inspect)?
			if (got == "ok") Ok(st) else if (got == "none") Err("the page has no boot hold (serve.mjs gives it to a page URL with hold)") else Err("no such line; the boink lines: ${got}")
		}
		# SP5 (BOINK_SPECS 6.22): the HTTP stubs of the page's hook (platforms/web/www/test-http.js).
		# A stub with `:chunks` answers a transfer's reads (F10, stream.js) with a body stream.
		StubHttp({ label, url, status, body, headers, after, chunks, every }) => {
			hs = Str.join_with(headers.map(|h| "[${js_str(h.name)}, ${js_str(h.value)}]"), ", ")
			cs = Str.join_with(chunks.map(js_str), ", ")
			http!(page, "stub(${js_str(label)}, ${js_str(url)}, ${status.to_str()}, ${js_str(body)}, [${hs}], ${after.to_str()}, [${cs}], ${every.to_str()})").map_ok(|_| st)
		}
		StubHttpReject({ label, kind, detail }) => {
			how = match kind {
				Network => "network"
				Timeout => "timeout"
			}
			http!(page, "reject(${js_str(label)}, '${how}', ${js_str(detail)})").map_ok(|_| st)
		}
		RunEffect(n) => {
			quiet!(page)?
			http!(page, "run(${n.to_str()})").map_ok(|_| st)
		}
		ExpectPendingEffects(want) => {
			quiet!(page)?
			got = http!(page, "pending()")?
			if (got == want.to_str()) Ok(st) else Err("${got} pending")
		}
		ExpectRequest({ url, method, headers, body, count }) => {
			quiet!(page)?
			hs = Str.join_with(headers.map(|h| "[${js_str(h.name)}, ${js_str(h.value)}]"), ", ")
			text = match body {
				Any => "null"
				Is(b) => js_str(b)
			}
			http!(page, "expect(${js_str(url)}, ${js_str(method)}, [${hs}], ${text}, ${count.to_str()})").map_ok(|_| st)
		}
		Ime(what) => ime!(st, what)
		# The element's own handler for EVENT: an event that does not bubble reaches no other.
		Dispatch({ target, event, data: _ }) => {
			why = on_loc!(page, target, "(el) => { const e = ${js_str(event)}; if (!Object.getOwnPropertySymbols(el).some((s) => el[s]?.[e])) return 'no ' + e + ' handler on the element'; el.dispatchEvent(new Event(e, { cancelable: true })); return '' }")?
			if (why == "") Ok(st) else Err(why)
		}
		_ => Err("${Step.name(s)} does not run on web")
	}

of_tape : Step -> Bool
of_tape = |step|
	match step {
		Host({ words: ["tape", ..], .. }) | Host({ words: ["expect", "tape-turns", _], .. }) => Bool.True
		_ => Bool.False
	}

tape_file : Str -> Str
tape_file = |name| ".tmp/${name}.tape"

## A call of the tape hook that answers '' or why it fails.
tape! = |page, call| {
	why = page.evaluate!("window.testTape ? ${call} : 'the page has no tape hook (serve.mjs gives it to a page URL with tape)'").map_err(Str.inspect)?
	if (why.is_empty()) Ok({}) else Err(why)
}

## Load the page again, so the app is new, and play the tape: a frame each `ms` until no turn is
## left. Each turn's command list must have the hash of the tape.
play! = |page, st, name, ms| {
	bytes = Path.read_bytes!(Path.unix(tape_file(name))).map_err(|e| "cannot read ${tape_file(name)}: ${Str.inspect(e)}")?
	step_ms = U64.from_str(ms) ?? 16
	tape!(page, "testTape.keep('${to_hex(bytes)}')")?
	open!(page, st.url, st.start)?
	quiet!(page)?
	tape!(page, "testTape.refused()")?
	# The loop starts after the mount, when the add-on of the game is loaded, so each frame waits
	# a moment for that. 10 s with no turn: the loop stands still.
	tape!(page, "(async () => { let left = testTape.left(), since = performance.now(); while (testTape.left() > 0) { testClock.advance(${step_ms.to_str()}); await new Promise((r) => testClock.realTimeout(r, 0)); if (testTape.left() < left) { left = testTape.left(); since = performance.now() } else if (performance.now() - since > 10000) return testTape.result() || left + ' turns were not played: the page waits for ' + (testTape.waits() || 'the next turn') } return testTape.result() })()")?
	Ok(st)
}

of_hex : Str -> List(U8)
of_hex = |text| {
	digit = |c| if (c >= 'a') c - 'a' + 10 else c - '0'
	bytes = text.to_utf8()
	var $out = List.with_capacity(bytes.len() // 2)
	var $i = 0.U64
	while $i + 1 < bytes.len() {
		$out = $out.append(digit(bytes.get($i) ?? 0) * 16 + digit(bytes.get($i + 1) ?? 0))
		$i = $i + 2
	}
	$out
}

to_hex : List(U8) -> Str
to_hex = |bytes| {
	digit = |n| if (n < 10) '0' + n else 'a' + n - 10
	var $out = List.with_capacity(2 * bytes.len())
	for b in bytes {
		$out = $out.append(digit(b // 16)).append(digit(b % 16))
	}
	Str.from_utf8($out) ?? ""
}

## Call the JS effect hook (platforms/web/www/test-js.js): `testJs.CALL`, as a string.
js_hook! = |page, call| {
	missing = "the page has no JS effect hook (serve.mjs gives it to a page URL with js)"
	got = page.evaluate!("(async () => window.testJs ? String(await testJs.${call}) : '${missing}')()").map_err(Str.inspect)?
	if (got == missing) Err(got) else Ok(got)
}

## How test-js.js names a staged answer, and its text.
answer_parts : [Reply(Str), Fail(Str), Throw(Str), Hold, Handle] -> (Str, Str)
answer_parts = |answer|
	match answer {
		Reply(json) => ("ok", json)
		Fail(json) => ("fail", json)
		Throw(message) => ("throw", message)
		Hold => ("hold", "")
		Handle => ("handle", "")
	}

## The staged answers as the JSON `[[name, how, text]]` that test-js.js reads from the URL.
staged_json : List({ name : Str, answer : [Reply(Str), Fail(Str), Throw(Str), Hold, Handle] }) -> Str
staged_json = |answers| {
	rows = answers.map(
		|a| {
			(how, text) = answer_parts(a.answer)
			"[${js_str(a.name)}, ${js_str(how)}, ${js_str(text)}]"
		},
	)
	"[${Str.join_with(rows, ",")}]"
}

## Each byte of `s` as `%XX`, for a query value.
percent : Str -> Str
percent = |s| {
	digit = |n| Str.from_utf8_lossy([if (n < 10) '0' + n else 'A' + n - 10])
	Str.join_with(s.to_utf8().map(|b| "%${digit(b // 16)}${digit(b % 16)}"), "")
}

## `expect frame-stats NAME [max] N`: counter NAME, in the order of `framestats.Name`, is N (or at most N).
frames! = |page, st, name, n, at_most| {
	names = ["turns", "vsync", "arrival", "lists", "reads", "dropped", "allocs", "bytes", "moved", "shared", "refreshes", "largest"]
	counted!(page, st, "frames", names, name, |k| "app.exports.stat_all(${(18 + k).to_str()})", n, at_most)
}

## The names of `(host expect copies NAME ...)`, in the order of `framestats.CopyName` and game.js `copies`.
copy_names : List(Str)
copy_names = ["list_bytes", "list_copied", "raw_bytes", "raw_copied"]

## The fields of jobs.js `jobStats` for the names of `service-stats`.
service_fields : List(Str)
service_fields = ["counted", "allocs", "abytes", "services"]

## Counter NAME of `names` (its index `k` gives the JavaScript expression `js(k)`, which may
## await) is N, or at most N.
counted! = |page, st, what, names, name, js, n, at_most| {
	k = names.fold_with_index(names.len(), |found, x, i| if (x == name) i else found)
	if k == names.len() {
		Err("no ${what} counter ${name}")
	} else {
		got = page.evaluate!("(async () => String(${js(k)}))()").map_err(Str.inspect)?
		want = U64.from_str(n) ?? 0
		have = U64.from_str(got) ?? 0
		if if (at_most) have <= want else have == want {
			Ok(st)
		} else {
			Err("${what} ${name}: ${got}, expected ${if (at_most) "at most " else ""}${n}")
		}
	}
}

## Call the HTTP stubs' hook (platforms/web/www/test-http.js): `testHttp.CALL`. Its answer is
## '' (the step holds) or why it fails; `pending()` answers its count.
http! = |page, call| {
	got = page.evaluate!("window.testHttp ? String(testHttp.${call} ?? '') : 'the page has no HTTP stubs (serve.mjs gives them to a page URL with http)'").map_err(Str.inspect)?
	if (call == "pending()" or got.is_empty()) Ok(got) else Err(got)
}

## The port hooks take `app.onPortCall` (test-ports.js `install`): 'ok', or why a hook
## found nothing to hook (no port map, no fire export, no port-call map), which fails the
## spec. `none` is the answer of a page without the hooks.
install_ports! = |page, none| {
	got = page.evaluate!("window.testPorts ? testPorts.install(app) : ${none}").map_err(Str.inspect)?
	if (got == "ok") Ok({}) else Err(got)
}

## The options of a pointer step as the JavaScript object of `Missing.pointer!` (EV2).
ptr_js : Str, Step.Ptr, U64, I64 -> Str
ptr_js = |act, o, ms, dy| {
	button = match o.button {
		Auto => "auto"
		Primary => "primary"
		Middle => "middle"
		Secondary => "secondary"
		Back => "back"
		Forward => "forward"
	}
	kind = match o.kind {
		Mouse => "mouse"
		Pen => "pen"
		Touch => "touch"
	}
	pressure = match o.pressure {
		Set(p) => p.to_str()
		Auto => "null"
	}
	"{ act: ${js_str(act)}, button: ${js_str(button)}, mods: [${Str.join_with(o.mods.map(js_str), ", ")}], kind: ${js_str(kind)}, pressure: ${pressure}, clicks: ${o.clicks.to_str()}, id: ${o.id.to_str()}, zoom: ${bool_js(o.zoom)}, ms: ${ms.to_str()}, dy: ${dy.to_str()} }"
}

## The real mouse with no move before it (EV2): a press, a move or a release of the left button
## at the middle of the element, through Chromium's DevTools protocol (`Input.dispatchMouseEvent`,
## tests/spec/cdp.mjs `input`). The page gets trusted events, so a `|capture` takes the pointer,
## and a press moves nothing first (Playwright's mouse moves to the element, and its moves carry
## no button that a press of this protocol holds). `st.pressed`: the button is down.
mouse! = |page, st, loc, kind| {
	at = on_loc!(page, loc, "(el) => { el.scrollIntoView({ block: 'nearest', inline: 'nearest' }); const r = el.getBoundingClientRect(); return '\"x\":' + (r.left + r.width / 2) + ',\"y\":' + (r.top + r.height / 2) }")?
	pressed = kind == "mousePressed" or (kind == "mouseMoved" and st.pressed)
	button = if (kind == "mouseMoved" and !st.pressed) "none" else "left"
	cdp!(st, ["input", "[[\"Input.dispatchMouseEvent\",{\"type\":\"${kind}\",${at},\"button\":\"${button}\",\"buttons\":${if (pressed) "1" else "0"},\"clickCount\":${if (kind == "mouseMoved") "0" else "1"}}]]"])?
	Ok({ ..st, pressed })
}

## Run tests/spec/cdp.mjs with `args` on the page of the run, through Chromium's DevTools
## protocol on the port SPEC_CDP_PORT (the runner starts Chromium with it).
cdp! = |st, args| {
	port = Env.var_str!("SPEC_CDP_PORT").map_err(|_| "this step needs Chromium's DevTools port in SPEC_CDP_PORT (scripts/spec-web.sh sets it)")?
	all = ["tests/spec/cdp.mjs", port, st.base].concat(args).map(OsStr.from_str)
	match Cmd.new(OsStr.from_str("node")).args(all).timeout(Duration.millis(10000)).capture!() {
		Ok(_) => Ok({})
		Err(BadExitStatus(out)) => Err(Str.from_utf8_lossy(out.stdout_bytes).trim())
		Err(e) => Err(Str.inspect(e))
	}
}

## The `ime` step (JF1): a composition in the focused field through Chromium's DevTools
## protocol (`cdp!`). A browser has no input method to switch on or off: `enable` and
## `disable` do nothing.
ime! = |st, what| {
	args = match what {
		Enable | Disable => []
		Preedit({ text, cursor: AtEnd }) => ["preedit", text, "end"]
		Preedit({ text, cursor: At(at) }) => ["preedit", text, at.to_str()]
		Commit(text) => ["commit", text]
		ClearCommit(text) => ["clear-commit", text]
	}
	if args.is_empty() {
		return Ok(st)
	}
	cdp!(st, args).map_err(|e| "ime: ${e}").map_ok(|_| st)
}

## A task check: the task failures since the last one are none (`Err(NoText)`) or exactly
## one, `Ok(text)`. A failure is an entry of `taskFailures`, "PATH: ERROR" (an abandoned
## task's too); `taskErrors` holds the errors of failed tasks, so neither list may grow
## unchecked. It passes with the counts it saw, where the next task check starts.
task_check! = |page, st, want| {
	text = match want {
		Ok(t) => js_str(t)
		Err(NoText) => "null"
	}
	js = "(() => { const f = app.taskFailures.slice(${st.failures.to_str()}), e = app.taskErrors.slice(${st.errors.to_str()}), want = ${text}; const ok = want === null ? f.length === 0 && e.length === 0 : f.length === 1 && f[0] === want; if (ok) return 'ok ' + app.taskFailures.length + ' ' + app.taskErrors.length; if (f.length === 0 && e.length === 0) return 'no task failed'; return f.length + ' task failure(s): ' + f.join(' | ') + (e.length > 0 ? '; errors: ' + e.join(' | ') : '') })()"
	got = page.evaluate!(js).map_err(Str.inspect)?
	match got.split_on(" ") {
		["ok", f, e] => Ok({ ..st, failures: U64.from_str(f) ?? 0, errors: U64.from_str(e) ?? 0 })
		_ => Err(got)
	}
}

## The raw response of a GET of `url`, a path on the run's base URL or a whole URL:
## basic-cli's `Http.send!`, no redirect followed, 5 s at most.
get! = |base, url| {
	whole = if (url.starts_with("/")) "${base}${url}" else url
	request = Request.from_method(GET).with_uri(whole).with_timeout(TimeoutMilliseconds(5000))
	Http.send!(request, {}).map_err(|e| "GET ${whole}: ${Str.inspect(e)}")
}

## Why the runtime did not adopt the server's nodes, or "" (it reads no test hook).
adopted_js : Str
adopted_js = "(() => { const h = window.app?.hydration; if (!h) return 'the page has no app.hydration'; return h.hydrated === true ? '' : 'not hydrated: ' + (h.error ?? 'app.hydration.hydrated is ' + h.hydrated) })()"

## Why the page did not hydrate with the server's nodes, or "".
hydrated_js : Str
hydrated_js = "(() => { const h = window.app?.hydration; if (!h) return 'the page has no app.hydration'; if (h.hydrated !== true) return 'not hydrated: ' + (h.error ?? 'app.hydration.hydrated is ' + h.hydrated); const kept = window.serverNodes; if (!Array.isArray(kept)) return 'the page keeps no server nodes (window.serverNodes, the test hook of a check-flavor page script)'; const now = [...document.querySelectorAll(\"#app *:not(.boink-spacer)\")]; if (now.length !== kept.length) return now.length + ' elements under #app, ' + kept.length + ' server nodes'; const k = now.findIndex((n, i) => n !== kept[i]); return k < 0 ? '' : 'element ' + k + ' under #app (<' + now[k].localName + '>) is not the server node' })()"

## Whether the numbers of `got` (space-separated) are each within 0.5 of `want`
## (the Blitz harness's tolerance for boxes and offsets).
near_all : Str, List(Dec) -> Bool
near_all = |got, want| {
	nums = got.split_on(" ").map(|v| Dec.from_str(v) ?? -1000000)
	nums.len() == want.len() and List.map2(nums, want, |a, b| Dec.abs(a - b) <= 0.5).all(|ok| ok)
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
	# `Primary` is Playwright's `ControlOrMeta`: Meta on macOS, Control elsewhere (row KE0).
	mods = [(c.primary, ControlOrMeta), (c.ctrl, Control), (c.alt, Alt), (c.shift, Shift), (c.meta, Meta)].keep_if(|(held, _)| held).map(|(_, m)| m)
	letter_keys = [KeyA, KeyB, KeyC, KeyD, KeyE, KeyF, KeyG, KeyH, KeyI, KeyJ, KeyK, KeyL, KeyM, KeyN, KeyO, KeyP, KeyQ, KeyR, KeyS, KeyT, KeyU, KeyV, KeyW, KeyX, KeyY, KeyZ]
	digit_keys = [Digit0, Digit1, Digit2, Digit3, Digit4, Digit5, Digit6, Digit7, Digit8, Digit9]
	named = [
		("Escape", Escape),
		("Enter", Enter),
		("Tab", Tab),
		("Backspace", Backspace),
		("Delete", Delete),
		("Insert", Insert),
		("Space", Space),
		(" ", Space),
		("ArrowUp", ArrowUp),
		("ArrowDown", ArrowDown),
		("ArrowLeft", ArrowLeft),
		("ArrowRight", ArrowRight),
		("Home", Home),
		("End", End),
		("PageUp", PageUp),
		("PageDown", PageDown),
		# The function keys: the parity specs of JF1 write the model from a key subscription
		# (`F2`, `F7`, `F8` of tests/parity/edits/app.roc), as the Blitz cases do.
		("F1", F1),
		("F2", F2),
		("F3", F3),
		("F4", F4),
		("F5", F5),
		("F6", F6),
		("F7", F7),
		("F8", F8),
		("F9", F9),
		("F10", F10),
		("F11", F11),
		("F12", F12),
		("-", Minus),
		("=", Equal),
		(",", Comma),
		(".", Period),
		("/", Slash),
		(";", Semicolon),
		("'", Quote),
		("`", Backquote),
		("[", BracketLeft),
		("]", BracketRight),
		("\\", Backslash),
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
