# A form (examples/form_tpl, FM4): a `Form` of a draft that binds to the inputs, a `valid` schema,
# an async name check, a submit and rows, against the dev server (platforms/web/www/serve.mjs:
# /api/names/<name>, /api/signup, /api/form-stats counts every request and logs the ones the
# client dropped), on the check host.
# - No message before a field is visited; blur shows it (and `aria-invalid`); a checkbox shows
#   its message on change, with no blur.
# - A submit with issues sends nothing and focuses the first invalid field.
# - Fast typing in `name` asks the server about the last name only (the sleep is the debounce);
#   a newer edit aborts the older check's request.
# - A 422 puts the server's text at `email` and focuses it; an email edited while a slow 422 is on
#   its way drops it (`since`); a double click sends one POST; a 201 says "Saved" and the draft is
#   the initial value.
# - Removing a row keeps the message of the rows after it on their rows (keys); a 422 pointer by
#   index lands on its row.
# - An unmount during a slow POST aborts the request.
# - The render law holds after each step.
app [main!] {
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import pf.Sleep
import Browser

main! = |_args| {
	{ browser, page } = Browser.open!("form_tpl", "#name")?
	expect_eq!(page, "${stats("DELETE")}.posts", "0", Reset)?

	# The mount: nothing shows.
	expect_eq!(page, "${text_of("state")} + '|' + ${text_of("clean")} + '|' + ${text_of("name-msg")}", "editing|clean|", Mount)?
	law!(page, LawMount)?

	# A field shows its issue once it is visited, not while it is typed in.
	page.find("#name").fill!("a")?
	expect_eq!(page, "${text_of("name-msg")} + '|' + ${attr_of("name", "aria-invalid")}", "|false", Typing)?
	blur!(page, "name")?
	expect_eq!(page, "${text_of("name-msg")} + '|' + ${attr_of("name", "aria-invalid")}", "At least 2 characters|true", Blur)?
	law!(page, LawBlur)?

	# A checkbox is touched in the act of its change: no blur.
	expect_eq!(page, text_of("agree-msg"), "", AgreeQuiet)?
	page.find("#agree").check!()?
	page.find("#agree").uncheck!()?
	expect_eq!(page, text_of("agree-msg"), "Required", AgreeChange)?

	# An invalid submit shows every issue, sends nothing and focuses the first invalid field.
	page.find("#save").click!()?
	# The focus comes from the focus effect after the render: wait for it (at most 2 s).
	wait_eq!(page, "${text_of("email-msg")} + '|' + ${text_of("counts")} + '|' + document.activeElement.id + '|' + ${stats("GET")}.posts", "Not an email address|submits 1 focus 1|name|0", Invalid, 20)?
	law!(page, LawInvalid)?

	# Fast typing: "an", then "ann" before the debounce ends. One request, for "ann"; it is taken.
	page.find("#name").fill!("an")?
	page.find("#name").fill!("ann")?
	wait_eq!(page, text_of("name-msg"), "That name is taken", Taken, 40)?
	expect_eq!(page, "${stats("GET")}.names.ann + '|' + (${stats("GET")}.names.an || 0)", "1|0", OneHit)?
	law!(page, LawTaken)?

	# A newer edit aborts the older check: the first request is slow (1.5 s).
	page.find("#name").fill!("slowann")?
	wait_eq!(page, text_of("checking"), "checking...", Checking, 40)?
	page.find("#name").fill!("carol")?
	wait_eq!(page, "${stats("GET")}.aborts.join(',')", "GET /api/names/slowann", Aborted, 40)?
	wait_eq!(page, "${text_of("name-msg")} + '|' + ${text_of("checking")}", "|", Checked, 40)?
	law!(page, LawAborted)?

	# A 422 shows the server's text at its field and focuses it.
	page.find("#email").fill!("taken@example.com")?
	page.find("#agree").check!()?
	page.find("#save").click!()?
	wait_eq!(page, text_of("email-msg"), "already registered", Server422, 40)?
	expect_eq!(page, "${text_of("state")} + '|' + document.activeElement.id", "editing|email", Server422Focus)?
	law!(page, LawServer422)?

	# An edit of `email` while a slow 422 is on its way drops it: the answer is for the old text.
	page.find("#email").fill!("slow422@example.com")?
	page.find("#save").click!()?
	wait_eq!(page, text_of("state"), "sending", Slow422Sending, 40)?
	page.find("#email").fill!("slow422b@example.com")?
	wait_eq!(page, text_of("state"), "editing", Slow422Done, 60)?
	expect_eq!(page, text_of("email-msg"), "", Slow422Dropped)?
	law!(page, LawSlow422)?

	# A double click: one POST. A 201 gives "Saved", and the draft is the initial value.
	page.find("#email").fill!("late1@example.com")?
	expect_eq!(page, "${stats("DELETE")}.posts", "0", Reset2)?
	page.find("#save").click!()?
	page.find("#save").click!()?
	wait_eq!(page, text_of("state"), "sent", Sent, 60)?
	expect_eq!(page, "${text_of("outcome")} + '|' + ${text_of("clean")} + '|' + ${stats("GET")}.posts", "Saved|clean|1", SentOnce)?
	law!(page, LawSent)?

	# Rows: three, the first and the third empty. Removing the first keeps the third's message.
	page.find("#add").click!()?
	page.find("#add").click!()?
	page.find("#add").click!()?
	page.find("#row-r2").fill!("x")?
	page.find("#save").click!()?
	expect_eq!(page, "${text_of("row-r1-msg")} + '|' + ${text_of("row-r2-msg")} + '|' + ${text_of("row-r3-msg")}", "Required||Required", RowMessages)?
	page.find("#rm-r1").click!()?
	expect_eq!(page, "${text_of("row-r2-msg")} + '|' + ${text_of("row-r3-msg")} + '|' + document.querySelectorAll('.row').length", "|Required|2", RowRemoved)?
	law!(page, LawRows)?

	# A server's index pointer (`#/rows/1/label`) lands on the row with that key (r3), not on r2.
	page.find("#email").fill!("ok@example.com")?
	page.find("#row-r3").fill!("bad")?
	page.find("#save").click!()?
	wait_eq!(page, "${text_of("row-r2-msg")} + '|' + ${text_of("row-r3-msg")}", "|not allowed", RowPointer, 40)?
	law!(page, LawPointer)?
	page.find("#row-r3").fill!("fine")?
	page.find("#save").click!()?
	wait_eq!(page, text_of("state"), "sent", RowsSent, 40)?

	# An unmount during a slow POST aborts it, and the form is editable again when it comes back.
	page.find("#email").fill!("late2@example.com")?
	expect_eq!(page, "${stats("DELETE")}.aborts.length", "0", Reset3)?
	page.find("#save").click!()?
	wait_eq!(page, "${text_of("state")} + '|' + ${stats("GET")}.posts", "sending|1", Sending, 40)?
	page.find("#hide").click!()?
	wait_eq!(page, "${stats("GET")}.aborts.join(',')", "POST /api/signup", PostAborted, 40)?
	expect_eq!(page, "${text_of("state")} + '|' + !document.getElementById('form')", "editing|true", Unmounted)?
	page.find("#show").click!()?
	expect_eq!(page, "document.getElementById('name').value + '|' + document.getElementById('email').value", "carol|late2@example.com", Remounted)?
	law!(page, LawUnmount)?
	browser.close!()?
	Ok({})
}

text_of = |id| "(document.getElementById('${id}') || {}).textContent"

attr_of = |id, name| "document.getElementById('${id}').getAttribute('${name}')"

# The dev server's counters (a synchronous request, so the expression gives a value):
# `{ names: {name: hits}, posts, aborts: [...] }`. DELETE resets them.
stats = |method| "((m) => { const x = new XMLHttpRequest(); x.open(m, '/api/form-stats', false); x.send(); return JSON.parse(x.responseText); })('${method}')"

blur! = |page, id| {
	_ = Browser.eval!(page, "document.getElementById('${id}').blur()")?
	Ok({})
}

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
