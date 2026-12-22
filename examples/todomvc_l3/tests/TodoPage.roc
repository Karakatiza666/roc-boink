# Helpers of key_calls_test.roc, the count test of this directory, copied from the Joy
# TodoMVC (examples/todomvc_l3/tests/, licenses/joy/); `close!` also checks the render law. The
# behavior tests are specs now (examples/todomvc_l3/specs/, SP5d), where these helpers are
# locators (`row`, `label`, `toggle`) and steps (`add!`, `edit!`). Not a test itself: the
# runner only spawns files ending in _test.roc, so this module can sit here. Launching is
# spelled out rather than borrowed from tests/e2e/Browser.roc, so this
# directory stands on its own.
import pf.Cmd
import pf.Duration
import pf.Env
import pf.OsStr
import pf.Stdout
import playwright.Playwright exposing [assert!]
import "../../../tests/e2e/alloc_limits.txt" as alloc_limits : Str

TodoPage :: [].{

	## The environment of the Playwright driver, and so of the browser it starts: this
	## program's, without DISPLAY, WAYLAND_DISPLAY, DBUS_SESSION_BUS_ADDRESS, XAUTHORITY and
	## SSH_AUTH_SOCK (HD3). The browser is headless; with them it could reach the caller's
	## desktop, session bus, X cookie and SSH agent.
	env! = |{}| Env.dict!().keep_if(|(name, _)| !(["DISPLAY", "WAYLAND_DISPLAY", "DBUS_SESSION_BUS_ADDRESS", "XAUTHORITY", "SSH_AUTH_SOCK"].contains(name.display())))

	## Launch a browser on the app and wait for it to boot. The new-todo
	## input only exists once the wasm has rendered, so waiting for it
	## means every test starts against a running app.
	##
	## The URL under test comes from JOY_E2E_URL, which the scripts
	## set (scripts/e2e-web.sh, boink-e2e.sh, l3-sets.sh). Without it, a test
	## run on its own targets localhost, port JOY_WATCH_PORT (8000).
	## Every server answers under /todomvc/, so one URL fits them all.
	open! = |{}| {
		env = TodoPage.env!({})
		{ browser, page } = Playwright.launch_page_with!(
			{ new: |program| Cmd.new(program).clear_envs().envs(env), os_str: OsStr.from_str, spawn!: Cmd.Command.spawn_leashed!, millis: Duration.millis },
			{ timeout: TimeoutMilliseconds(10000) },
		)?
		watch_port = Env.var_str!("JOY_WATCH_PORT") ?? "8000"
		base = Env.var_str!("JOY_E2E_URL") ?? "http://localhost:${watch_port}"
		# BOINK_PAGE_AS holds `NAME=SERVED` pairs, space apart (scripts/boink-e2e.sh serves the template as todomvc).
		name = (Env.var_str!("BOINK_PAGE_AS") ?? "").split_on(" ").fold(
			"todomvc_l3",
			|acc, kv| match kv.split_on("=") {
				[k, v] if k == "todomvc_l3" => v
				_ => acc
			},
		)
		page.navigate!("${base}/${name}/")?
		assert!(page.find(".new-todo").is_visible())?
		Ok({ browser, page })
	}

	## Check the render law and the debug check, then close the browser. The
	## page compares the live DOM with the static render of the model after
	## each update. The check host reports broken promises (docs 6.7).
	close! = |browser, page| {
		law = page.evaluate!("app.promises.length > 0 ? 'promises: ' + app.promises.join(' | ') : app.law.fails === 0 && app.law.checks > 0 ? 'ok' : JSON.stringify(app.law)")?
		if law == "ok" {
			browser.close!()
		} else {
			Err(RenderLawBroken(law))
		}
	}

	## Type a title into the new-todo input and press Enter.
	add! = |page, title| {
		page.find(".new-todo").fill!(title)?
		page.key_press!(".new-todo", Enter, [])
	}

	## Double-click the nth todo's label to start editing it. Dispatched
	## via JS because roc-playwright has no double-click yet. Joy binds the
	## handler on the label itself, so the synthetic event lands exactly
	## where a real double-click would.
	edit! = |page, n| {
		js =
			\\(() => {
			\\    const el = document.querySelector('${label(n)}');
			\\    if (!el) return 'ElementNotFound';
			\\    el.dispatchEvent(new MouseEvent('dblclick', {bubbles: true}));
			\\    return 'ok';
			\\})()
		result = page.evaluate!(js)?
		if result == "ok" {
			Ok({})
		} else {
			Err(NoTodoToEdit(n))
		}
	}

	## Selectors for the nth (1-based) todo in the list.
	row : U64 -> Str
	row = |n| ".todo-list li:nth-child(${n.to_str()})"

	label : U64 -> Str
	label = |n| "${row(n)} label"

	toggle : U64 -> Str
	toggle = |n| "${row(n)} .toggle"

	## The "all" report (docs/BOINK_WRITES.md 3.2): prints how many holes read
	## all and how many handlers write all, over the templates the check host has
	## mounted, so the user sees where a label scope would pay. Without sets all are all.
	labels! = |page, name| {
		got = page.evaluate!("(s => s(1) + ' of ' + s(0) + ' holes read all, ' + s(3) + ' of ' + s(2) + ' handlers write all')(app.exports.stat_all)")?
		Stdout.line!("labels ${name}: ${got}")
	}

	## The allocation gate (docs/TEMPLATES_DESIGN.md 12.3), as `Browser.allocs!` in
	## tests/e2e/Browser.roc: the Roc allocation calls and bytes of the last update
	## must not be over the limit of `<JOY_OPT>/<scenario>` in tests/e2e/alloc_limits.txt.
	allocs! = |page, scenario| {
		got = page.evaluate!("String(app.exports.stat_allocs() + ' ' + app.exports.stat_alloc_bytes())")?
		key = "${Env.var_str!("JOY_OPT") ?? "speed"}/${scenario}"
		line = "${key} ${got}"
		# ALLOC_RECORD set: print the line (for a new build or a changed limit) and go on.
		if Env.var_str!("ALLOC_RECORD").is_ok() {
			Stdout.line!("alloc-limit ${line}")?
			return Ok({})
		}
		(n, b) = numbers(got)
		found = alloc_limits.split_on("\n").find_first(|l| l.starts_with("${key} "))
		match found {
			Ok(l) => {
				(ln, lb) = numbers(l.drop_prefix("${key} "))
				if (n > ln or b > lb) Err(AllocsOverLimit(line, "limit ${ln.to_str()} ${lb.to_str()}")) else Ok({})
			}
			Err(_) => Err(AllocLimitMissing(line))
		}
	}

	numbers : Str -> (U64, U64)
	numbers = |s| {
		ws = s.split_on(" ").keep_if(|w| !w.is_empty())
		(U64.from_str(ws.get(0) ?? "") ?? 0, U64.from_str(ws.get(1) ?? "") ?? 0)
	}
}

# Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
