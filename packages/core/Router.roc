import Ctx
import Codec

## `Router`: where the app is, as a value, and the commands that move it. A host (the web's
## `router.js`, Blitz, macOS, DVUI, the spec runner) keeps the history and reports every
## navigation, whether a click, `Router.push!`, Back or a deep link, as one text on the port
## `boink.nav`; `Router.event` reads it and `Router.apply` moves `Nav`. The app changes its
## model in that one place. An app that does not import `Router` pays nothing.
##
## | Command (`Router.push!` ...) | Text sent on `boink.nav` | The host answers with |
## |---|---|---|
## | `start!` | `start\nBASE\nTRANSITIONS\nURLS` (`Path` or `Hash`) | nothing |
## | `push!` | `push\nURL` | `push\nINDEX\nURL` |
## | `replace!` | `replace\nURL` | `replace\nINDEX\nURL` |
## | `go!` | `go\nN` | `pop\nINDEX\nURL` (nothing past either end) |
## | `load!` | `load\nURL` | nothing: a full document load |
## | `reset!` | `reset\nURL0\nURL1...` | `pop`, `replace` and `push` events up to the last URL (the web: one `replace`) |
## | `proceed!`, `stay!` | `proceed`, `stay` | the held navigation's event, or `stay` |
##
## A host that holds a navigation (a mounted `<boink:leave>`) answers with
## `held\nKIND\nINDEX\nURL` instead of the event. A desktop host that keeps no URLs gives
## `""` for the URL of a `pop`; `Router.apply` takes it from the entries of `Nav`.
##
## A link from outside to a running or starting mobile app comes as `link\nURL`; `Router.link`
## reads it (the generated router of `routes/` does it, with the pages above the link's page).
##
## ```roc
## nav = Router.start("/posts?page=2", 0)
## Router.path(nav.url) == "/posts"
## Router.segments("/a%20b/c") == ["a b", "c"]
## ```
Router := [Router].{

	## A navigation as a host reports it on the port `boink.nav`: the entry index after it
	## and the URL (`""` when the host keeps no URLs: the desktop hosts).
	Event : [Push(U64, Str), Replace(U64, Str), Pop(U64, Str)]

	## A navigation away that a mounted `<boink:leave when={...}>` holds.
	Held : [None, Held(Router.Event)]

	## Where the app is. `entries` mirrors the history stack: on the web the entries before
	## this page load are `""` until visited; on the desktop it is the stack.
	Nav : { url : Str, at : U64, entries : List(Str), held : Router.Held }

	## The first `Nav`: the URL of the first entry and its index in the history.
	start : Str, U64 -> Router.Nav
	start = |url, at| { url, at, entries: put(List.repeat("", at), at, url), held: None }

	## `nav` after a navigation the host performed. A push drops the entries after it; a
	## pop with no URL takes the one of its entry. A performed navigation ends a hold.
	apply : Router.Nav, Router.Event -> Router.Nav
	apply = |nav, ev|
		match ev {
			Push(i, url) => { url, at: i, entries: put(nav.entries.sublist({ start: 0, len: i }), i, url), held: None }
			Replace(i, url) => { url, at: i, entries: put(nav.entries, i, url), held: None }
			Pop(i, url) => {
				seen = if (url == "") nav.entries.get(i) ?? "" else url
				{ url: seen, at: i, entries: put(nav.entries, i, seen), held: None }
			}
		}

	## The text of the port `boink.nav` as an event: `push\n3\n/url`, `replace\n3\n/url`,
	## `pop\n2\n/url`, a held navigation `held\npush\n4\n/url`, or `stay`.
	event : Str -> Try([Nav(Router.Event), Held(Router.Event), Stay], [BadEvent])
	event = |text|
		match text.split_on("\n") {
			["stay"] => Ok(Stay)
			["held", kind, i, .. as rest] => Ok(Held(Router.kind_event(kind, i, rest)?))
			[kind, i, .. as rest] => Ok(Nav(Router.kind_event(kind, i, rest)?))
			_ => Err(BadEvent)
		}

	kind_event : Str, Str, List(Str) -> Try(Router.Event, [BadEvent])
	kind_event = |kind, i, rest| {
		at = match U64.from_str(i) {
			Ok(n) => n
			Err(_) => return Err(BadEvent)
		}
		url = Str.join_with(rest, "\n")
		match kind {
			"push" => Ok(Push(at, url))
			"replace" => Ok(Replace(at, url))
			"pop" => Ok(Pop(at, url))
			_ => Err(BadEvent)
		}
	}

	## The URL of a `link\nURL` text of the port: the system opened the app with a link.
	## `Router.event` gives `Err(BadEvent)` for that text, so an app that asks only for events
	## ignores links.
	link : Str -> Try(Str, [NotLink])
	link = |text|
		match text.split_on("\n") {
			["link", url] => Ok(url)
			_ => Err(NotLink)
		}

	## The path of a URL, with no query and no fragment.
	path : Str -> Str
	path = |url| before(before(url, "#"), "?")

	## The query of a URL, with no `?` and no fragment.
	query : Str -> Str
	query = |url| after(before(url, "#"), "?")

	## The fragment of a URL, with no `#`.
	fragment : Str -> Str
	fragment = |url| after(url, "#")

	## The segments of a URL's path, percent-decoded. A repeated, leading or trailing `/`
	## makes no segment.
	segments : Str -> List(Str)
	segments = |url| Router.path(url).split_on("/").keep_if(|s| s != "").map(Router.decode_segment)

	## There is a page to go back to.
	can_back : Router.Nav -> Bool
	can_back = |nav| nav.at > 0

	## A path segment written for a URL: everything but letters, digits and `-._~` is `%XX`
	## (of the UTF-8 bytes).
	encode_segment : Str -> Str
	encode_segment = |s| Str.from_utf8_lossy(s.to_utf8().join_map(escape_byte))

	## A path segment read from a URL: `%XX` is a byte. A `%` that no two hex digits follow
	## stays as it is. `+` stays a plus (it is a space only in a query).
	decode_segment : Str -> Str
	decode_segment = |s| {
		b = s.to_utf8()
		var $out = []
		var $i = 0.U64
		while $i < b.len() {
			c = b.get($i) ?? 0
			hi = hex_value(b.get($i + 1) ?? 0)
			lo = hex_value(b.get($i + 2) ?? 0)
			match (c, hi, lo) {
				(37, Ok(h), Ok(l)) => {
					$out = $out.append(h * 16 + l)
					$i = $i + 3
				}
				_ => {
					$out = $out.append(c)
					$i = $i + 1
				}
			}
		}
		Str.from_utf8_lossy($out)
	}

	## The typed search params of the current URL (`Codec.form({})` is the codec of a flat
	## record). Read when it is needed, so it is never stale: a missing key is a
	## `Try(_, [Missing])` field, a repeated one a `List`, and a value that does not read is
	## `Err(Invalid(reason))`.
	search : Router.Nav, Codec(a) -> Try(a, [Invalid(Str)])
	search = |nav, codec| codec.decode(Router.query(nav.url).to_utf8())

	## `href` with its query replaced by the form of `value`, and its fragment kept. An empty
	## form leaves no `?`.
	with_search : Str, Codec(a), a -> Try(Str, [Unencodable(Str)])
	with_search = |href, codec, value| {
		bytes = codec.encode(value)?
		q = match Str.from_utf8(bytes) {
			Ok(text) => text
			Err(_) => return Err(Unencodable("search: not UTF-8"))
		}
		frag = if (href.contains("#")) "#${Router.fragment(href)}" else ""
		Ok("${Router.path(href)}${if (q == "") "" else "?${q}"}${frag}")
	}

	## Tell the host the base path of the app's URLs, whether a route change runs in a view
	## transition, and the URL form: history URLs (`Path`, `/posts/3` under the base) or hash
	## URLs (`Hash`, `#/posts/3`). The first command of a routed app (the generated `Routes`
	## sends it from `Build.roc`'s `Web`); a host that keeps no URLs ignores it.
	start! : c, { base : Str, transitions : Bool, urls : [Path, Hash] } => {} where [c.port_send! : c, Str, Str => {}]
	start! = |ctx, { base, transitions, urls }|
		Router.send!(
			ctx,
			"start\n${base}\n${if (transitions) "true" else "false"}\n${
				match urls {
					Path => "Path"
					Hash => "Hash"
				}
			}",
		)

	## A new history entry. `href` of another origin is a full load.
	push! : c, Str => {} where [c.port_send! : c, Str, Str => {}]
	push! = |ctx, href| Router.send!(ctx, "push\n${href}")

	## The URL of the current entry, in place.
	replace! : c, Str => {} where [c.port_send! : c, Str, Str => {}]
	replace! = |ctx, href| Router.send!(ctx, "replace\n${href}")

	## The whole history, the first entry first, and the app at the last: for a log-out or a
	## link from outside. The entries at the start with the same URL stay (on a phone, their
	## screens keep their state); the others are made new. The web cannot write its history:
	## it replaces the current entry with the last URL. No URL does nothing.
	reset! : c, List(Str) => {} where [c.port_send! : c, Str, Str => {}]
	reset! = |ctx, urls|
		if (urls.is_empty()) {} else Router.send!(ctx, "reset\n${Str.join_with(urls, "\n")}")

	## `n` entries along the history: -1 is Back, 1 is Forward. Past either end nothing happens.
	go! : c, I64 => {} where [c.port_send! : c, Str, Str => {}]
	go! = |ctx, n| Router.send!(ctx, "go\n${n.to_str()}")

	## A full document load (a reload, a same-origin page that is not the app's).
	load! : c, Str => {} where [c.port_send! : c, Str, Str => {}]
	load! = |ctx, href| Router.send!(ctx, "load\n${href}")

	## Run the held navigation, ignoring the leave guard once. Nothing when none is held.
	proceed! : c, Router.Nav => {} where [c.port_send! : c, Str, Str => {}]
	proceed! = |ctx, nav|
		match nav.held {
			Held(_) => Router.send!(ctx, "proceed")
			None => {}
		}

	## Drop the held navigation (a held Back was already undone by the host).
	stay! : c, Router.Nav => {} where [c.port_send! : c, Str, Str => {}]
	stay! = |ctx, nav|
		match nav.held {
			Held(_) => Router.send!(ctx, "stay")
			None => {}
		}

	send! : c, Str => {} where [c.port_send! : c, Str, Str => {}]
	send! = |ctx, text| ctx.port_send!("boink.nav", text)
}

# `entries` with `url` at index `i`; the entries before it that are missing are `""`.
put : List(Str), U64, Str -> List(Str)
put = |entries, i, url| {
	n = entries.len()
	padded = if (i >= n) entries.concat(List.repeat("", i + 1 - n)) else entries
	padded.set(i, url) ?? padded
}

# The text before the first `sep`, or all of it.
before : Str, Str -> Str
before = |s, sep| (s.split_on(sep).first()) ?? s

# The text after the first `sep` (with the later `sep`s), or "".
after : Str, Str -> Str
after = |s, sep| Str.join_with(s.split_on(sep).drop_first(1), sep)

# A letter, a digit or `-._~` stays; any other byte is `%XX`.
escape_byte : U8 -> List(U8)
escape_byte = |b|
	if (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122) or b == 45 or b == 46 or b == 95 or b == 126 {
		[b]
	} else {
		[37, hex_digit(b // 16), hex_digit(b % 16)]
	}

hex_digit : U8 -> U8
hex_digit = |n| if (n < 10) n + 48 else n + 55

hex_value : U8 -> Try(U8, [NotHex])
hex_value = |c|
	if c >= 48 and c <= 57 {
		Ok(c - 48)
	} else if c >= 65 and c <= 70 {
		Ok(c - 55)
	} else if c >= 97 and c <= 102 {
		Ok(c - 87)
	} else {
		Err(NotHex)
	}
