import pf.Cmd
import pf.Duration
import pf.Env
import pf.OsStr
import playwright.Playwright exposing [assert!]

## Shared plumbing for the browser tests of the block host. A copy of
## reference/joy/tests/e2e/Browser.roc, plus the render law check.
Browser :: [].{

	## The URL of the dev server.
	base! = |{}| Env.var_str!("JOY_E2E_URL") ?? "http://127.0.0.1:8788"

	open! = |app_name, ready| Browser.open_at!("${app_name}/", ready)

	## Open a path under the dev server, for example "hydrate/?mangle".
	open_at! = |path, ready| {
		base = Browser.base!({})
		{ browser, page } = Playwright.launch_page_with!(
			{ new: Cmd.new, os_str: OsStr.from_str, spawn!: Cmd.Command.spawn_leashed!, millis: Duration.millis },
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
}
