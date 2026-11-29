## The flags of a page: what the server knows about the request, as one string that
## the page carries to the browser (the web platform's `init! : Str, Ctx(Model) => Model`).
## The server builds its model from the exact string it embeds, through `decode`,
## as the browser does, so the two models are equal by construction.
##
## The codec: one field per line, in a fixed order. Each field is escaped `%` to `%25`,
## then newline to `%0A`; `decode` splits on newlines and undoes `%0A`, then `%25`
## (every `%` in an encoded field starts `%25` or `%0A`, so no other match).
## The field count is fixed: a missing field decodes to "", so an old page does not
## crash a new library. No parser is linked into the browser's wasm (JSON costs about 31 KB).
Flags := { path : Str, query : Str, motd : Str }.{
	is_eq : _

	## `path` and `query` are raw (percent-encoded, as in the request line); `motd` is
	## data the server adds for this request.
	make : { path : Str, query : Str, motd : Str } -> Flags
	make = |r| Flags.{ path: r.path, query: r.query, motd: r.motd }

	path : Flags -> Str
	path = |Flags.{ path: p, .. }| p

	query : Flags -> Str
	query = |Flags.{ query: q, .. }| q

	motd : Flags -> Str
	motd = |Flags.{ motd: m, .. }| m

	encode : Flags -> Str
	encode = |Flags.{ path: p, query: q, motd: m }| Str.join_with([p, q, m].map(escape), "\n")

	decode : Str -> Flags
	decode = |s| {
		fields = s.split_on("\n").map(unescape)
		Flags.{ path: fields.get(0) ?? "", query: fields.get(1) ?? "", motd: fields.get(2) ?? "" }
	}
}

escape : Str -> Str
escape = |field| field.replace_each("%", "%25").replace_each("\n", "%0A")

unescape : Str -> Str
unescape = |field| field.replace_each("%0A", "\n").replace_each("%25", "%")

round : { path : Str, query : Str, motd : Str } -> Bool
round = |r| Flags.decode(Flags.encode(Flags.make(r))) == Flags.make(r)

expect round({ path: "/items/3", query: "name=Ada", motd: "hi" })
expect round({ path: "", query: "", motd: "" })
expect round({ path: "/a%0Ab", query: "x=%25&y=%0A", motd: "100%" })
expect round({ path: "/", query: "", motd: "two\nlines\n" })
expect round({ path: "/%", query: "%%0A%25", motd: "\n%\n" })
expect round({ path: "/x", query: "", motd: "</script><!-- Zoë \u(2028) é" })
expect Flags.encode(Flags.make({ path: "/p", query: "q=1", motd: "a\nb%" })) == "/p\nq=1\na%0Ab%25"
# A missing field decodes to "" (an old page with fewer fields).
expect Flags.decode("/only") == Flags.make({ path: "/only", query: "", motd: "" })
expect Flags.decode("") == Flags.make({ path: "", query: "", motd: "" })
