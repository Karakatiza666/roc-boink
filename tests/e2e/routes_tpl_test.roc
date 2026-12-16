# The web router host on the routed example (examples/routes_tpl, rt-router.md 12): what the spec
# runner cannot see.
# - Links router.js leaves to the browser: Ctrl, Shift and the middle button, `target`,
#   `rel=external`, another origin (each click's `defaultPrevented` is false; a recorder after
#   router.js's listener then stops the load); a plain click is a push.
# - A fragment link of the same page goes to the browser (the URL gets `#team`, the window scrolls
#   to it, the app's page stays).
# - Scroll: a push to a new route starts at the top, a push that changes only the query keeps the
#   offsets, Back restores those of its entry for the window and for the element with
#   `data-boink-scroll`, and a reload keeps them (sessionStorage).
# - Focus and announcement: after a route change the app's root has the focus and the `aria-live`
#   region reads the new title.
# - `beforeunload` is asked while a post's draft has text, not without one.
# - A URL with a trailing slash is replaced with the one without it.
app [main!] {
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import pf.Sleep
import Browser

main! = |_args| {
	# The page's URL ends in `/`: the router replaces it.
	{ browser, page } = Browser.open!("routes_tpl", "#to-home")?
	wait_eq!(page, path_js, "/routes_tpl", RootSlash, 40)?

	# The clicks router.js leaves to the browser: the recorder runs after its listener (on the
	# document, router.js's is on the app's root), notes whether the click was taken, and stops
	# the load itself.
	_ = Browser.eval!(page, "(window.taken = [], document.addEventListener('click', (e) => { window.taken.push(e.defaultPrevented); e.preventDefault(); }), 1)")?
	click_with!(page, "#to-about", "{ ctrlKey: true }")?
	click_with!(page, "#to-about", "{ shiftKey: true }")?
	click_with!(page, "#to-about", "{ button: 1 }")?
	click_with!(page, "#to-tab", "{}")?
	click_with!(page, "#to-full", "{}")?
	click_with!(page, "#to-example", "{}")?
	expect_eq!(page, "window.taken.join(' ') + ' ' + ${path_js}", "false false false false false false /routes_tpl", Untaken)?
	# A plain click is a push.
	click_with!(page, "#to-about", "{}")?
	wait_eq!(page, "window.taken.at(-1) + ' ' + ${path_js}", "true /routes_tpl/about", Taken, 40)?
	# A reload drops the recorder.
	page.reload!()?
	wait_eq!(page, "!!document.getElementById('about')", "true", Reloaded, 40)?

	# The fragment link of this page: the browser's, which scrolls to its target.
	click!(page, "#to-team")?
	wait_eq!(page, "${path_js} + location.hash + ' ' + (scrollY > 1000) + ' ' + !!document.getElementById('about')", "/routes_tpl/about#team true true", Fragment, 40)?

	# A new route: the top, the focus on the app's root, the title announced.
	click!(page, "#to-posts")?
	wait_eq!(page, "${path_js} + ' ' + scrollY + ' ' + document.activeElement.id + ' ' + ${live}", "/routes_tpl/posts 0 app Posts", NewRoute, 40)?
	# Offsets of the window and of the box, then a push of the query only: kept.
	_ = Browser.eval!(page, "(scrollTo(0, 700), document.getElementById('box').scrollTop = 300, 1)")?
	click!(page, "#next-page")?
	wait_eq!(page, "${path_js} + location.search + ' ' + scrollY + ' ' + (document.getElementById('box') || {}).scrollTop", "/routes_tpl/posts?page=2 700 300", QueryKept, 40)?
	# A post: the top. Back: the offsets of the list's entry, for the window and the box.
	click!(page, "#post-3")?
	wait_eq!(page, "${path_js} + ' ' + scrollY", "/routes_tpl/posts/3 0", PostTop, 40)?
	page.go_back!()?
	wait_eq!(page, "${path_js} + location.search + ' ' + scrollY + ' ' + (document.getElementById('box') || {}).scrollTop", "/routes_tpl/posts?page=2 700 300", BackRestored, 40)?
	# A reload keeps them.
	page.reload!()?
	wait_eq!(page, "${path_js} + location.search + ' ' + scrollY + ' ' + (document.getElementById('box') || {}).scrollTop", "/routes_tpl/posts?page=2 700 300", ReloadRestored, 40)?

	# `beforeunload` while a post's draft has text.
	click!(page, "#post-3")?
	wait_eq!(page, "!!document.getElementById('draft')", "true", Post, 40)?
	expect_eq!(page, unload, "false", NoDraftNoAsk)?
	fill!(page, "#draft", "words")?
	expect_eq!(page, unload, "true", DraftAsks)?
	fill!(page, "#draft", "")?
	expect_eq!(page, unload, "false", EmptyDraftNoAsk)?
	law!(page, Law)?

	# A deep link with a trailing slash: replaced, and its page shows.
	page.navigate!("${Browser.base!({})}/routes_tpl/about/")?
	wait_eq!(page, "${path_js} + ' ' + !!document.getElementById('about')", "/routes_tpl/about true", TrailingSlash, 40)?
	law!(page, LawSlash)?
	browser.close!()?
	Ok({})
}

path_js = "location.pathname"

# What the `aria-live` region of router.js reads.
live = "(document.querySelector('[aria-live]') || {}).textContent"

# Whether the page asks before it unloads: a `beforeunload` that a listener cancels.
unload = "(() => { const e = new Event('beforeunload', { cancelable: true }); dispatchEvent(e); return e.defaultPrevented })()"

click! = |page, sel| {
	_ = Browser.eval!(page, "(() => { document.querySelector('${sel}').click(); return 1 })()")?
	Ok({})
}

# A click with mouse event options (modifier keys, the button).
click_with! = |page, sel, opts| {
	_ = Browser.eval!(page, "(() => { document.querySelector('${sel}').dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true, ...${opts} })); return 1 })()")?
	Ok({})
}

fill! = |page, sel, text| {
	_ = Browser.eval!(page, "(() => { const el = document.querySelector('${sel}'); el.value = '${text}'; el.dispatchEvent(new Event('input', { bubbles: true })); return 1 })()")?
	Ok({})
}

law! = |page, label| {
	got = Browser.law!(page)?
	if (got.starts_with("ok ")) Ok({}) else Err(RenderLaw(label, got))
}

expect_eq! = |page, js, want, label| {
	got = Browser.eval!(page, js)?
	if (got == want) Ok({}) else Err(Mismatch(label, got))
}

wait_eq! = |page, js, want, label, tries| {
	got = Browser.eval!(page, js)?
	if got == want {
		Ok({})
	} else if tries == 0 {
		Err(Mismatch(label, got))
	} else {
		Sleep.millis!(100)?
		wait_eq!(page, js, want, label, tries - 1)
	}
}
