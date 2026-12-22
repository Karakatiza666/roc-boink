import pf.Cmd
import pf.Duration
import pf.Env
import pf.OsStr
import pf.Sleep
import pf.Stdout
import playwright.Playwright exposing [assert!]
import "alloc_limits.txt" as alloc_limits : Str

## Shared plumbing for the browser tests of the block host. From
## Joy's tests/e2e/Browser.roc (licenses/joy/), plus the render law check.
Browser :: [].{

	## The URL of the dev server.
	base! = |{}| Env.var_str!("JOY_E2E_URL") ?? "http://127.0.0.1:8788"

	## BOINK_PAGE_AS holds `NAME=SERVED` pairs, space apart: the build serves the app NAME under SERVED
	## (the template build of a test written for an L3 app, scripts/boink-e2e.sh).
	open! = |app_name, ready| {
		pairs = (Env.var_str!("BOINK_PAGE_AS") ?? "").split_on(" ")
		name = pairs.fold(
			app_name,
			|acc, kv| match kv.split_on("=") {
				[k, v] if k == app_name => v
				_ => acc
			},
		)
		Browser.open_at!("${name}/", ready)
	}

	## The environment of the Playwright driver, and so of the browser it starts: this
	## program's, without DISPLAY, WAYLAND_DISPLAY, DBUS_SESSION_BUS_ADDRESS, XAUTHORITY and
	## SSH_AUTH_SOCK (HD3). The browser is headless; with them it could reach the caller's
	## desktop, session bus, X cookie and SSH agent.
	## tests/browser-env/run.sh checks it.
	env! = |{}| Env.dict!().keep_if(|(name, _)| !(["DISPLAY", "WAYLAND_DISPLAY", "DBUS_SESSION_BUS_ADDRESS", "XAUTHORITY", "SSH_AUTH_SOCK"].contains(name.display())))

	## Open a path under the dev server, for example "hydrate_l3/?mangle".
	open_at! = |path, ready| {
		base = Browser.base!({})
		env = Browser.env!({})
		{ browser, page } = Playwright.launch_page_with!(
			{ new: |program| Cmd.new(program).clear_envs().envs(env), os_str: OsStr.from_str, spawn!: Cmd.Command.spawn_leashed!, millis: Duration.millis },
			{ timeout: TimeoutMilliseconds(10000) },
		)?
		page.navigate!("${base}/${path}")?
		assert!(page.find(ready).is_visible())?
		Ok({ browser, page })
	}

	## The page runs in check mode: after each update it compares the live DOM
	## with the static render of the model. "ok N" when all N checks passed and
	## the debug check found no broken promise (docs 6.7).
	law! = |page| page.evaluate!("app.promises.length > 0 ? 'promises: ' + app.promises.join(' | ') : app.law.fails === 0 ? 'ok ' + app.law.checks : JSON.stringify(app.law.first)")

	## Evaluate a JS expression in the page, as a string.
	eval! = |page, js| page.evaluate!("String(${js})")

	## Poll the JS expression `js` (as a string, see [eval!]) every 100 ms until it is
	## `want`, after at most `tries` more polls. The failure is `Mismatch(label, got)`
	## with the last value seen.
	wait_eq! = |page, js, want, label, tries| Browser.wait_eq_every!(100, page, js, want, label, tries)

	## [wait_eq!] with a poll interval of `step_ms` milliseconds.
	wait_eq_every! = |step_ms, page, js, want, label, tries| {
		got = Browser.eval!(page, js)?
		if got == want {
			Ok({})
		} else if tries == 0 {
			Err(Mismatch(label, got))
		} else {
			Sleep.millis!(step_ms)?
			Browser.wait_eq_every!(step_ms, page, js, want, label, tries - 1)
		}
	}

	## The allocation gate (docs/TEMPLATES_DESIGN.md 12.3): the Roc allocation calls and
	## requested bytes of the last update (check host: `stat_allocs`,
	## `stat_alloc_bytes`) must not be over the committed limit of
	## `<JOY_OPT>/<scenario>` in tests/e2e/alloc_limits.txt. A build or scenario with
	## no line there fails too, with the line to add. With ALLOC_RECORD set it prints
	## the line ("alloc-limit ...") and does not fail.
	allocs! = |page, scenario| {
		got = Browser.eval!(page, "app.exports.stat_allocs() + ' ' + app.exports.stat_alloc_bytes()")?
		key = "${Env.var_str!("JOY_OPT") ?? "speed"}/${scenario}"
		line = "${key} ${got}"
		# ALLOC_RECORD set: print the line (for a new build or a changed limit) and go on.
		if Env.var_str!("ALLOC_RECORD").is_ok() {
			Stdout.line!("alloc-limit ${line}")?
			return Ok({})
		}
		(n, b) = Browser.numbers(got)
		match Browser.limit_of(key) {
			Ok((ln, lb)) => if n > ln or b > lb Err(AllocsOverLimit(line, "limit ${ln.to_str()} ${lb.to_str()}")) else Ok({})
			Err(_) => Err(AllocLimitMissing(line))
		}
	}

	## The "all" report (docs/BOINK_WRITES.md 3.2): prints how many holes read
	## all and how many handlers write all, over the templates the check host has
	## mounted, so the user sees where a label scope would pay. Without sets all are all.
	labels! = |page, name| {
		got = page.evaluate!("(s => s(1) + ' of ' + s(0) + ' holes read all, ' + s(3) + ' of ' + s(2) + ' handlers write all')(app.exports.stat_all)")?
		Stdout.line!("labels ${name}: ${got}")
	}

	## The two numbers of "calls bytes".
	numbers : Str -> (U64, U64)
	numbers = |s| {
		ws = s.split_on(" ").keep_if(|w| !w.is_empty())
		(U64.from_str(ws.get(0) ?? "") ?? 0, U64.from_str(ws.get(1) ?? "") ?? 0)
	}

	## The limit of `key`: its line `key calls bytes` in alloc_limits.txt.
	limit_of : Str -> Try((U64, U64), [NoLimit])
	limit_of = |key| {
		found = alloc_limits.split_on("\n").find_first(|l| l.starts_with("${key} "))
		match found {
			Ok(l) => Ok(Browser.numbers(l.drop_prefix("${key} ")))
			Err(_) => Err(NoLimit)
		}
	}
}

# Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
