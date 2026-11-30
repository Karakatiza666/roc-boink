# Storage in direct-style tasks on the web host (examples/storage.roc, docs/gpu/DESIGN.md
# 5.3, kinds 70 to 73 and 82 to 84).
# - Two tasks start at the mount, each a get then a set of "n". A storage call does not
#   wait (`NO_WAIT` in host.zig), so no task runs between them: 1 and 2, and "n" is 2.
#   With JSPI a storage call through `js_wait` suspends the task, and the other task's
#   get comes between: both give 1.
# - A task canceled while it waits, which then writes its key and ends `Ok`, writes nothing
#   (status 2, runtime.js `ioCall`) and settles nothing (`roc_settle` drops it, TC3); a task
#   that is not canceled writes its key. A canceled task node's end writes nothing
#   (`finish_task` drops it, TC3).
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

	# `#kept` (from the mount) writes its key.
	wait_eq!(page, text_of("kept"), "kept", Kept, 40)?
	# `#late` starts, and is hidden while it waits: canceled. It ignores the `Canceled`
	# answer and ends `Ok` (TC3): it writes nothing and settles nothing, so the check host
	# reports no settle that reached a block that went (the law's promises). The settles
	# (`stat_all(5)`, check host) are those of `#a`, `#b` and `#kept`. The hide also cancels
	# the `#ticker` task node, whose end writes nothing: the hide is one update
	# (`stat_all(13)`, the check host's updates; two when the canceled task's end write applied).
	page.find("#show").click!()?
	wait_eq!(page, "!!document.getElementById('late-wait') && !!document.getElementById('ticker')", "true", LateWaits, 40)?
	_ = Browser.eval!(page, "window.updates0 = app.exports.stat_all(13)")?
	page.find("#hide").click!()?
	wait_eq!(page, "app.tasks()", "0", TasksEnded, 40)?
	expect_eq!(page, "app.exports.stat_all(13) - window.updates0", "1", HideOneUpdate)?
	expect_eq!(page, "${stored("kept")} + ' ' + ${stored("late")}", "written null", CanceledWritesNothing)?
	expect_eq!(page, "app.exports.stat_all(5)", "3", CanceledSettlesNothing)?
	# The check host reads the engine's promises at an update (runtime.js `apply`), and the
	# canceled tasks ended with none: show again, so a promise their ends broke (a settle
	# that reached the block that went) is read before the law.
	page.find("#show").click!()?
	wait_eq!(page, "!!document.getElementById('late-wait')", "true", LateWaitsAgain, 40)?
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
