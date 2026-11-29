# Storage in direct-style tasks on the web host (examples/storage.roc, docs/gpu/DESIGN.md
# 5.3, kinds 70 to 73 and 82 to 84).
# - Two tasks start at the mount, each a get then a set of "n". A storage call does not
#   wait (`NO_WAIT` in host.zig), so no task runs between them: 1 and 2, and "n" is 2.
#   With JSPI a storage call through `js_wait` suspends the task, and the other task's
#   get comes between: both give 1.
# - A task canceled while it waits, which then writes its key, writes nothing (status 2,
#   runtime.js `ioCall`); a task that is not canceled writes its key.
# - The keys are under the default prefix: the path of the wasm URL and ":".
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.32.0/3MnQnCrtfe6XS5qx58MnAGU6iWk8i1N24MYfoejcWeax.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import pf.Sleep
import Browser

text_of = |id| "(document.getElementById('${id}') || {}).textContent"

stored = |key| "localStorage.getItem(new URL('./app.wasm', location).pathname + ':${key}')"

main! = |_args| {
	{ browser, page } = Browser.open!("storage", "#show")?
	expect_eq!(page, "typeof WebAssembly.Suspending", "function", Jspi)?

	# Both mount tasks ran their get and set without the other between.
	wait_eq!(page, "${text_of("a")} + ' ' + ${text_of("b")}", "1 2", Bumps, 40)?
	expect_eq!(page, stored("n"), "2", N)?
	expect_eq!(page, "Object.keys(localStorage).sort().join(' ')", "/storage/app.wasm:n", Prefix)?

	# `#late` starts, and is hidden while it waits: canceled. `#kept` writes its key.
	page.find("#show").click!()?
	wait_eq!(page, "!!document.getElementById('late-wait')", "true", LateWaits, 40)?
	page.find("#hide").click!()?
	wait_eq!(page, text_of("kept"), "kept", Kept, 40)?
	Sleep.millis!(300)?
	expect_eq!(page, "${stored("kept")} + ' ' + ${stored("late")}", "written null", CanceledWritesNothing)?
	law!(page, Law)?

	browser.close!()?
	Ok({})
}

expect_eq! = |page, js, want, label| {
	got = Browser.eval!(page, js)?
	if got == want Ok({}) else Err(Mismatch(label, got))
}

# Poll every 100 ms, `tries` times.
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

law! = |page, label| {
	got = Browser.law!(page)?
	if got.starts_with("ok ") Ok({}) else Err(RenderLaw(label, got))
}
