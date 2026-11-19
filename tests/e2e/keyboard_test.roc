# The keyboard example on the block host (a port of
# reference/joy/tests/e2e/keyboard_test.roc). Document key subscriptions get real
# key events. "Stop listening" hides their `show` branches, so the listeners go away.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.32.0/3MnQnCrtfe6XS5qx58MnAGU6iWk8i1N24MYfoejcWeax.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import playwright.Playwright exposing [assert!, assert_with!]
import Browser

main! = |_args| {
	{ browser, page } = Browser.open!("keyboard", "#listen")?

	page.key_press_targetless!(KeyS, [])?
	assert!(page.find("#last-key").has_text("Last key: s (KeyS)"))?

	page.key_press_targetless!(Escape, [])?
	assert!(page.find("#keys-seen").has_text("Keys seen: 2"))?
	assert!(page.find("#escapes").has_text("Escapes: 1"))?

	# The element handler runs, and the key event goes on to the document.
	page.key_press!("#typing", KeyA, [])?
	assert!(page.find("#input-key").has_text("Input key: a"))?
	assert!(page.find("#keys-seen").has_text("Keys seen: 3"))?

	page.key_press!("#submitting", Enter, [])?
	page.key_press!("#submitting", KeyQ, [])?
	assert!(page.find("#submits").has_text("Submits: 1"))?

	# Hidden subscriptions: no listeners, the count stays.
	page.find("#listen").click!()?
	subs = Browser.eval!(page, "app.subs()")?
	if subs != "0" {
		Err(SubStillRunning(subs))
	}?
	page.key_press_targetless!(KeyX, [])?
	assert_with!(page.find("#keys-seen").has_text("Keys seen: 5"), { label: "listener not detached" })?

	page.find("#listen").click!()?
	page.key_press_targetless!(KeyZ, [])?
	assert_with!(page.find("#keys-seen").has_text("Keys seen: 6"), { label: "listener not reattached" })?

	law = Browser.law!(page)?
	if !law.starts_with("ok ") {
		Err(RenderLaw(law))
	}?
	browser.close!()?
	Ok({})
}
