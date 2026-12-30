import Io

## Notifications of the system, over the `Io` kinds 180 to 182. `post!`, `cancel!` and
## `permission!` run in a task and take its `io`. A host that has no notifications answers
## `Unsupported` with its reason. With `grants`, every call needs `Grant.notifications`.
##
## A click on a notification, or on one of its actions, comes to the template as
## `<boink:notification on={|r| ...} />`, where `r` is a `Notify.Response`.
##
## The requests of the host:
##
## | Kind | Call | `text` | Answer |
## |---|---|---|---|
## | 180 | post | NUL-separated: id, title, subtitle, body, `at`, sound (`1` or `0`), then an id and a title for each action | 200 posted |
## | 181 | cancel | the id | 200 |
## | 182 | permission | `ask`, or empty to ask nothing | 200 granted, 5 denied, 7 not asked |
Notify :: [].{

	## `id`: a new post with the same id replaces the old one. `at`: when to show it, in ms
	## since the epoch (left out: now). `actions`: at most 4 buttons, each with its own id.
	Post : {
		id : Str,
		title : Str,
		body ?: Str,
		subtitle ?: Str,
		at ?: I64,
		actions ?: List({ id : Str, title : Str }),
		sound ?: Bool,
	}

	## `Denied` the user refused notifications, `NotGranted` the app or this `Io` may not
	## post, `Unsupported` this host does not have the call (the reason), `Failed` anything
	## else (the reason).
	Err : [Denied, NotGranted, Unsupported(Str), Failed(Str), Canceled]

	## The click: `action` is "" for a click on the notification itself.
	Response : { id : Str, action : Str }

	## Show a notification. The host asks the user for permission once, at the first post.
	post! : Io(s), Notify.Post => Try({}, Notify.Err)
	post! = |io, post| {
		text = post_text(post)?
		result(io.op!(180, 0, text, []))
	}

	## Remove a notification that is waiting for its time or is on the screen.
	cancel! : Io(s), Str => {}
	cancel! = |io, id| {
		_ = io.op!(181, 0, id, [])
		{}
	}

	## Whether the app may post. With `Bool.True`, the system asks the user if it did not ask
	## yet. A host without notifications, and a refusal of the grants, answer `Denied`.
	permission! : Io(s), Bool => [Granted, Denied, NotAsked]
	permission! = |io, ask| permission_of(io.op!(182, 0, if (ask) "ask" else "", []))

	## The data of a `<boink:notification>` event.
	response : Str -> Notify.Response
	response = |event| {
		{ before, after } = event.split_first("\u(0)") ?? { before: event, after: "" }
		{ id: before, action: after }
	}
}

# The mark that `boink build` finds in a program that posts notifications
# (zig/boink/src/grants.zig): at least 24 bytes, so that it is not a small string.
post_mark : Str
post_mark = "boink:core.Notify.post!.mark"

max_actions : U64
max_actions = 4

# The text of kind 180. The mark goes in front and comes off again: the text is built at run
# time, so the compiler keeps the mark in every program that posts, and the host never sees it.
post_text : Notify.Post -> Try(Str, [Failed(Str)])
post_text = |post| {
	actions = post.?actions ?? []
	fields = [
		post.id,
		post.title,
		post.?subtitle ?? "",
		post.?body ?? "",
		(post.?at ?? 0).to_str(),
		if (post.?sound ?? Bool.False) "1" else "0",
	].concat(actions.fold([], |all, a| all.append(a.id).append(a.title)))
	if post.id == "" {
		Err(Failed("a notification needs an id"))
	} else if actions.len() > max_actions {
		Err(Failed("a notification has at most ${max_actions.to_str()} actions"))
	} else if actions.any(|a| a.id == "") {
		Err(Failed("a notification action needs an id"))
	} else if fields.any(|field| field.contains("\u(0)")) {
		Err(Failed("a notification text cannot hold a NUL"))
	} else {
		Ok(Str.join_with([post_mark].concat(fields), "\u(0)").drop_prefix("${post_mark}\u(0)"))
	}
}

result : Io.Answer -> Try({}, Notify.Err)
result = |r|
	match r.status {
		200 => Ok({})
		2 => Err(Canceled)
		# A refusal of `Io.restrict` or of the grants.
		3 if r.text.starts_with("denied:") or r.text.starts_with("not granted:") => Err(NotGranted)
		# Status 0 is the answer of a host that does not know the kind.
		0 | 3 => Err(Unsupported(r.text))
		5 => Err(Denied)
		_ => Err(Failed(r.text))
	}

permission_of : Io.Answer -> [Granted, Denied, NotAsked]
permission_of = |r|
	match r.status {
		200 => Granted
		7 => NotAsked
		_ => Denied
	}

# ------------------------------------------------------------ expects

expect post_text({ id: "a", title: "T" }) == Ok("a\u(0)T\u(0)\u(0)\u(0)0\u(0)0")
expect post_text({ id: "a", title: "T", subtitle: "S", body: "B", at: 5, sound: Bool.True, actions: [{ id: "x", title: "X" }] }) == Ok("a\u(0)T\u(0)S\u(0)B\u(0)5\u(0)1\u(0)x\u(0)X")
expect post_text({ id: "", title: "T" }).is_err()
expect post_text({ id: "a", title: "T\u(0)" }).is_err()
expect post_text({ id: "a", title: "T", actions: [{ id: "", title: "X" }] }).is_err()
expect post_text({ id: "a", title: "T", actions: List.repeat({ id: "x", title: "X" }, 4) }).is_ok()
expect post_text({ id: "a", title: "T", actions: List.repeat({ id: "x", title: "X" }, 5) }).is_err()
expect result({ status: 200, num: 0, text: "", body: [] }) == Ok({})
expect result({ status: 5, num: 0, text: "", body: [] }) == Err(Denied)
expect result({ status: 3, num: 0, text: "not granted: Grant.notifications", body: [] }) == Err(NotGranted)
expect result({ status: 3, num: 0, text: "not on this host", body: [] }) == Err(Unsupported("not on this host"))
expect permission_of({ status: 7, num: 0, text: "", body: [] }) == NotAsked
expect Notify.response("a\u(0)snooze") == { id: "a", action: "snooze" }
expect Notify.response("a\u(0)") == { id: "a", action: "" }
