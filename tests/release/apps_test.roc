# One page of the release-bundle apps in headless Chromium (scripts/release-apps.sh):
# RELEASE_PAGE is spa, tpl, counter or ssr, RELEASE_URL the page.
app [main!] {
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import pf.Cmd
import pf.Duration
import pf.Env
import pf.OsStr
import pf.Stdout
import playwright.Playwright exposing [assert!]

## The environment of the Playwright driver, and so of the browser it starts: this program's,
## without DISPLAY, WAYLAND_DISPLAY, DBUS_SESSION_BUS_ADDRESS, XAUTHORITY and SSH_AUTH_SOCK
## (HD3). The browser is headless; with them it could reach the caller's desktop, session bus,
## X cookie and SSH agent.
browser_env! = |{}| Env.dict!().keep_if(|(name, _)| !(["DISPLAY", "WAYLAND_DISPLAY", "DBUS_SESSION_BUS_ADDRESS", "XAUTHORITY", "SSH_AUTH_SOCK"].contains(name.display())))

main! = |_args| {
	kind = Env.var_str!("RELEASE_PAGE") ?? ""
	url = Env.var_str!("RELEASE_URL") ?? ""
	env = browser_env!({})
	{ browser, page } = Playwright.launch_page_with!(
		{ new: |program| Cmd.new(program).clear_envs().envs(env), os_str: OsStr.from_str, spawn!: Cmd.Command.spawn_leashed!, millis: Duration.millis },
		{ timeout: TimeoutMilliseconds(10000) },
	)?
	page.navigate!(url)?
	match kind {
		"spa" => {
			assert!(page.find("#free").has_text("2 free"))?
			page.find("#name").fill!("Ada")?
			page.find("#seat").click!()?
			assert!(page.find("#guests").has_text("Ada"))?
			assert!(page.find("#free").has_text("1 free"))?
			page.find("#name").fill!("Bo")?
			page.find("#seat").click!()?
			assert!(page.find("#full").is_visible())?
			eq!(page, "document.getElementById('name').value", "")?
			eq!(page, "document.querySelectorAll('#guests li').length", "2")?
			eq!(page, "document.querySelectorAll('#news .ui-toast').length", "2")?
			law!(page, url)?
		}
		"tpl" => {
			assert!(page.find("#total").has_text("total 3"))?
			page.find("#lines li:nth-child(2) .more").click!()?
			assert!(page.find("#total").has_text("total 4"))?
			assert!(page.find("#lines li:nth-child(2) .n").has_text("beans: 3"))?
			page.find("#filter").fill!("ri")?
			assert!(page.find("#hint").has_text("lines like ri"))?
			law!(page, url)?
		}
		"counter" => {
			# The wasm app renders after the load event; wait for it (as spa and tpl do) before reading the text.
			assert!(page.find("#increment").is_visible())?
			eq!(page, "document.getElementById('app').textContent", "+0-")?
			page.find("#increment").click!()?
			page.find("#increment").click!()?
			page.find("#decrement").click!()?
			eq!(page, "document.getElementById('app').textContent", "+1-")?
			law!(page, url)?
		}
		"ssr" => {
			assert!(page.find("#path").has_text("/plum/fig"))?
			# The page has an app only after the hydration, so the click waits for it.
			eq!(page, "new Promise((done) => { const wait = () => (window.app ? done(app.hydration.hydrated) : setTimeout(wait, 20)); wait(); })", "true")?
			# The runtime adopted the server's nodes.
			eq!(page, "window.serverText === document.getElementById('path').firstChild", "true")?
			page.find("#like").click!()?
			assert!(page.find("#likes").has_text("1"))?
			eq!(page, "[...document.querySelectorAll('#words li')].map((l) => l.textContent).join(' ')", "plum fig")?
		}
		_ => Err(UnknownPage(kind))?
	}
	browser.close!()?
	Stdout.line!("ok   ${kind} ${url}")?
	Ok({})
}

eq! = |page, js, want| {
	got = page.evaluate!("Promise.resolve(${js}).then(String)")?
	if (got == want) Ok({}) else Err(Got(js, got, want))
}

# On a check flavor each update compared the DOM with the static render of the model, and the
# check host found no broken promise. A release flavor makes no such check.
law! = |page, url| {
	want = if (url.ends_with("-check/")) "checked, 0 fails, 0 broken promises" else "unchecked"
	eq!(page, "app.law.checks > 0 ? 'checked, ' + app.law.fails + ' fails, ' + app.promises.length + ' broken promises' : 'unchecked'", want)
}
