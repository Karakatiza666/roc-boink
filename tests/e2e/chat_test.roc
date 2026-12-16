# Chat on the web (examples/chat/app.roc, the task code of examples/dvui/chat.roc;
# docs/gpu/DESIGN.md, phase 18 part 2): two websockets and an HTTP history at the
# same time, sends from handlers, a broadcast back, "is typing" from a restartable
# timer, and a reconnect after the server closes the chat socket.
app [main!] {
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import pf.Sleep
import Browser

text_js = |id| "document.getElementById('${id}').textContent"

has_message_js = |m| "${text_js("messages")}.split('\\n').includes('${m}') + ''"

main! = |_args| {
	{ browser, page } = Browser.open!("chat", "#draft")?

	# The history over HTTP and both sockets, at the same time.
	wait_eq!(page, "${text_js("status")} + '|' + ${text_js("links")}", "ready|chat online, presence online", Connected, 50)?
	expect_eq!(page, has_message_js("bot: welcome"), "true", History)?

	# Typing sends a presence event from the input handler; it comes back as
	# "me is typing..." and goes 3 s after the last one.
	page.find("#draft").fill!("hello")?
	wait_eq!(page, text_js("typing"), "me is typing...", Typing, 30)?

	# Enter sends from the submit handler; the server sends it to every chat
	# connection, so it comes back.
	page.key_press!("#draft", Enter, [])?
	wait_eq!(page, has_message_js("hello"), "true", SentAndBack, 30)?
	expect_eq!(page, "document.getElementById('draft').value", "", DraftCleared)?

	# The server closes the chat socket: the task sees it, writes offline, and
	# reconnects 0.5 s later in a new scope.
	_ = Browser.eval!(page, "(fetch('/ws/kick?route=/ws/chat', { method: 'POST' }), 'kicked')")?
	wait_eq!(page, text_js("links"), "chat offline, presence online", Kicked, 30)?
	wait_eq!(page, text_js("links"), "chat online, presence online", Reconnected, 30)?
	page.find("#draft").fill!("again")?
	page.key_press!("#draft", Enter, [])?
	wait_eq!(page, has_message_js("again"), "true", SentAfterReconnect, 30)?

	wait_eq!(page, text_js("typing"), "", TypingEnds, 50)?
	expect_eq!(page, "app.taskErrors.length + '|' + app.sockets()", "0|2", Healthy)?
	law = Browser.law!(page)?
	if !law.starts_with("ok ") {
		Err(RenderLaw(law))
	}?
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
