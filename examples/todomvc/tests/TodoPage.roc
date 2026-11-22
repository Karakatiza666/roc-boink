# Shared helpers for the browser tests, copied from the Joy TodoMVC
# (reference/joy/examples/todomvc/tests/). The tests run unchanged against the
# block host, and `close!` also checks the render law. Not a test itself: the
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

	## Launch a browser on the app and wait for it to boot. The new-todo
	## input only exists once the wasm has rendered, so waiting for it
	## means every test starts against a running app.
	##
	## The URL under test comes from JOY_E2E_URL, which both test runners
	## set: Joy's e2e.roc exports one shared server, this directory's
	## run.roc gives every worker its own. Without it, a test run on its
	## own (`roc tests/add_test.roc`) targets the ./watch.roc dev server.
	## Every server answers under /todomvc/, so one URL fits them all.
	open! = |{}| {
		{ browser, page } = Playwright.launch_page_with!(
			{ new: Cmd.new, os_str: OsStr.from_str, spawn!: Cmd.Command.spawn_leashed!, millis: Duration.millis },
			{ timeout: TimeoutMilliseconds(10000) },
		)?
		watch_port = Env.var_str!("JOY_WATCH_PORT") ?? "8000"
		base = Env.var_str!("JOY_E2E_URL") ?? "http://localhost:${watch_port}"
		page.navigate!("${base}/todomvc/")?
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

	## Destroy the nth todo. The destroy button is display:none until the
	## row is hovered, so hover first like a user would.
	destroy! = |page, n| {
		page.find(row(n)).hover!()?
		page.find("${row(n)} .destroy").click!()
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

	## The "all" report (docs/SHPADOINKLE_WRITES.md 3.2): prints how many holes read
	## all and how many handlers write all, over the templates the check host has
	## mounted, so the user sees where a label scope would pay. Without sets all are all.
	labels! = |page, name| {
		got = page.evaluate!("(s => s(1) + ' of ' + s(0) + ' holes read all, ' + s(3) + ' of ' + s(2) + ' handlers write all')(app.exports.stat_all)")?
		Stdout.line!("labels ${name}: ${got}")
	}

	## The allocation gate (docs/SHPC_DESIGN.md 12.3), as `Browser.allocs!` in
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
				if n > ln or b > lb Err(AllocsOverLimit(line, "limit ${ln.to_str()} ${lb.to_str()}")) else Ok({})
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
