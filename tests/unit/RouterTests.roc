import core.Codec
import core.Router

## `Router` (packages/core/Router.roc): the navigation events of the port `boink.nav`, the
## history mirror `Nav`, URL parts, segments and typed search params. The commands are
## `port_send!` calls; the native spec runner and the web specs run them.
RouterTests :: [].{}

Search : { q : Str, page : Try(U64, [Missing]), tags : List(Str) }

# ------------------------------------------------------------------ events

expect Router.event("push\n3\n/a?x=1#y") == Ok(Nav(Push(3, "/a?x=1#y")))
expect Router.event("replace\n0\n/") == Ok(Nav(Replace(0, "/")))
expect Router.event("pop\n2\n") == Ok(Nav(Pop(2, "")))
expect Router.event("held\npush\n4\n/b") == Ok(Held(Push(4, "/b")))
expect Router.event("stay") == Ok(Stay)
expect Router.event("push\nx\n/a") == Err(BadEvent)
expect Router.event("jump\n1\n/a") == Err(BadEvent)
expect Router.event("") == Err(BadEvent)

expect Router.link("link\n/posts/7?x=1") == Ok("/posts/7?x=1")
expect Router.link("push\n1\n/a") == Err(NotLink)
expect Router.link("link") == Err(NotLink)
expect Router.link("load\n/a") == Err(NotLink)
expect Router.event("link\n/posts/7") == Err(BadEvent)

# ------------------------------------------------------------------ history mirror

# A page load at entry 2 knows the entries before it only as "".
expect Router.start("/c", 2) == { url: "/c", at: 2, entries: ["", "", "/c"], held: None }
expect !Router.can_back(Router.start("/", 0))
expect Router.can_back(Router.start("/c", 2))

# Push adds an entry and drops the ones after it; replace keeps the stack; a pop moves along it
# and a desktop pop (no URL) takes the entry's URL.
expect {
	n0 = Router.start("/", 0)
	n1 = Router.apply(n0, Push(1, "/a"))
	n2 = Router.apply(n1, Push(2, "/b"))
	back = Router.apply(n2, Pop(1, ""))
	again = Router.apply(back, Push(2, "/c"))
	swapped = Router.apply(again, Replace(2, "/d"))
	n2.entries == ["/", "/a", "/b"] and back.url == "/a" and back.at == 1 and again.entries == ["/", "/a", "/c"] and swapped.entries == ["/", "/a", "/d"] and swapped.url == "/d"
}

# A navigation the host performed ends a hold.
expect {
	held = { ..Router.start("/", 0), held: Held(Push(1, "/a")) }
	Router.apply(held, Push(1, "/a")).held == None
}

# ------------------------------------------------------------------ URL parts

expect Router.path("/posts/3?x=1#top") == "/posts/3"
expect Router.path("/posts") == "/posts"
expect Router.path("#top") == ""
expect Router.query("/p?a=1&b=2#f") == "a=1&b=2"
expect Router.query("/p?a=1?b#f") == "a=1?b"
expect Router.query("/p#f?x") == ""
expect Router.fragment("/p?a=1#f#g") == "f#g"
expect Router.fragment("/p") == ""

expect Router.segments("/") == []
expect Router.segments("/a//b/") == ["a", "b"]
expect Router.segments("/a%20b/%C3%A9?x=%20#y") == ["a b", "é"]
expect Router.segments("/a+b/100%") == ["a+b", "100%"]
expect Router.segments("/%zz/%4") == ["%zz", "%4"]

expect Router.encode_segment("a b/é-._~") == "a%20b%2F%C3%A9-._~"
expect Router.decode_segment(Router.encode_segment("100% ünïcode/?#")) == "100% ünïcode/?#"

# ------------------------------------------------------------------ search

expect {
	nav = Router.start("/posts?q=a+b&tags=x&tags=y&page=3#top", 0)
	got : Try(Search, [Invalid(Str)])
	got = Router.search(nav, Codec.form({}))
	got == Ok({ q: "a b", page: Ok(3), tags: ["x", "y"] })
}

# A missing key is `Missing` (a required field that is absent is `Invalid`); a value that does not read is `Invalid`.
expect {
	nav = Router.start("/posts?q=z", 0)
	got : Try({ q : Str, page : Try(U64, [Missing]) }, [Invalid(Str)])
	got = Router.search(nav, Codec.form({}))
	got == Ok({ q: "z", page: Err(Missing) })
}

expect {
	nav = Router.start("/posts?q=z&page=many", 0)
	got : Try(Search, [Invalid(Str)])
	got = Router.search(nav, Codec.form({}))
	got.is_err()
}

# The query of an href is replaced, its path and fragment kept; an empty form leaves no `?`.
expect {
	s : Search
	s = { q: "a b", page: Ok(2), tags: ["x"] }
	Router.with_search("/posts?old=1#top", Codec.form({}), s) == Ok("/posts?page=2&q=a+b&tags=x#top")
}

expect {
	s : { q : Try(Str, [Missing]) }
	s = { q: Ok("a b") }
	Router.with_search("/n/", Codec.form({}), s) == Ok("/n/?q=a+b")
}

expect {
	empty : { tags : List(Str) }
	empty = { tags: [] }
	Router.with_search("/posts?old=1", Codec.form({}), empty) == Ok("/posts")
}
