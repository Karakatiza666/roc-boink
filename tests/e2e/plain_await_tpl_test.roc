# An `Html.await` in a plain view inside a template (examples/plain_await_tpl,
# BOINK_CONSOLIDATE AW11), on the check host. boink lowers the plain view at run time
# with the settle of the template's `ops`, so its await settles: the `then` part
# replaces the pending part. Before AW11 the view was lowered with `Template.lower`,
# whose settle does nothing, and the pending part stayed.
# - At the mount: the pending part, then the `then` part of key 1.
# - A write of `n` refreshes the settled part (its hole reads the model).
# - "next" writes the key `id`: the pending part again, then the `then` part of key 2.
# - A write outside the plain view's place while the task of key 2 waits: the law holds
#   (the model has a refcounted part, `note`, that the pending task must not hold; TC1).
# - A write outside the plain view's place keeps the settled part.
# - The render law holds after every step.
app [main!] {
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import pf.Sleep
import pf.Stdout
import Browser

main! = |_args| {
	{ browser, page } = Browser.open!("plain_await_tpl", "#next")?

	# At the mount: the task of key 1 settles.
	wait_eq!(page, text_of("got"), "1: \"after 500\" n=0", Mount, 40)?
	expect_eq!(page, "${awaits("0")} + '|' + ${awaits("1")} + '|' + !document.getElementById('loading')", "1|1|true", MountCounts)?
	law!(page, LawMount)?

	# A write of `n` refreshes the settled part.
	page.find("#bump").click!()?
	expect_eq!(page, text_of("got"), "1: \"after 500\" n=1", Bump)?
	law!(page, LawBump)?

	# A new key: the pending part, then the task of key 2 settles.
	page.find("#next").click!()?
	expect_eq!(page, text_of("loading"), "Loading 2", Pending)?
	law!(page, LawPending)?
	page.find("#other").click!()?
	expect_eq!(page, "${text_of("other")} + '|' + ${text_of("loading")}", "1|Loading 2", PendingWrite)?
	law!(page, LawPendingWrite)?
	wait_eq!(page, text_of("got"), "2: \"after 500\" n=1", Next, 40)?
	expect_eq!(page, "${awaits("0")} + '|' + ${awaits("1")}", "2|2", NextCounts)?
	law!(page, LawNext)?

	# A write outside the plain view's place.
	page.find("#other").click!()?
	expect_eq!(page, "${text_of("other")} + '|' + ${text_of("got")}", "2|2: \"after 500\" n=1", Other)?
	law!(page, LawOther)?
	browser.close!()?
	Stdout.line!("plain await tpl: 6 steps passed, render law after each")?
	Ok({})
}

text_of = |id| "(document.getElementById('${id}') || {}).textContent"

# `stat_all` 4 and 5 (check host): the tasks awaits started, the settles.
awaits = |k| "app.exports.stat_all(4 + ${k})"

law! = |page, label| {
	got = Browser.law!(page)?
	if got.starts_with("ok ") Ok({}) else Err(RenderLaw(label, got))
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
