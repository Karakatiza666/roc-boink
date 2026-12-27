## An element of the document as a `.boink` component of the app. `Static` copies the
## component's markup into the page when the app builds; `Use` writes a use of the component.
## `read` runs once for each element, in the plugin's `configure`, and gives the errors of the
## component's source; `expand` gives the text before and after the content of one element.
##
## The markup of a `Static` component: `{prop}` (in text, as an attribute, in a quoted
## attribute), `{@render children()}` and `{#if prop == literal}` (or `!=`, with `{:else if}`
## and `{:else}`) are decided here. A comment is left out, as boink leaves it out. Anything
## else in braces needs the component at run time, which is `Use`.
import Front
import md.Hole
import Out

Element :: [].{

	## A component: its module name and the text of its `.boink` file.
	Of : [Static(Str, Str), Use(Str, Str)]

	## The value of a prop: its text (for `{#if}`), its markup and its Roc expression.
	Value : { raw : Str, html : Str, roc : Str }

	## A part of the markup. `Val`, `Attr` and `Arg` are a prop in text or a quoted value, as
	## the whole value of an attribute, and as a prop of a component tag. `Kids` is the
	## content. `If` has the branches in order.
	Part := [
		Lit(Str),
		Val(Str),
		Attr(Str),
		Arg(Str),
		Kids,
		If(List({ test : [Is(Str, Str), Not(Str, Str), Else], parts : List(Part) })),
	]

	## An element after `read`: the parts to copy, or the tag and the props to give. `uses`
	## are lines for the script of the page.
	Ready : { uses : List(Str), form : [Copy(List(Part)), Tag(Str, List(Str))] }

	## The component of the element `el`, which gives `props`, and content when `kids`.
	read : Of, Str, List(Str), Bool -> Try(Ready, Str)
	read = |of, el, props, kids| {
		(name, text, static) =
			match of {
				Static(n, t) => (n, t, Bool.True)
				Use(n, t) => (n, t, Bool.False)
			}
		fail = |msg| Err("${name}.boink: ${msg}")
		file = split(text)
		script = read_script(file.script, static) ? |msg| "${name}.boink: ${msg}"
		match script.props.find_first(|p| !props.contains(p.name) and (static or !p.optional)) {
			Ok(p) => {
				gives = if (props.is_empty()) "no props" else ticks(props)
				return fail("`Props` has `${p.name}`. The element `${el}` gives ${gives}.")
			}
			Err(_) => {}
		}
		if static {
			b = no_comments(file.markup).trim().to_utf8()
			takes = if (kids) ticks(props.append("{@render children()}")) else ticks(props)
			got = read_parts({ b, props, takes }, 0) ? |msg| "${name}.boink: ${msg}"
			if got.next < b.len() {
				fail("`${lossy(b.drop_first(got.next).take_first(12))}` has no open `{#if}`.")
			} else if !kids and count(got.parts) != Ok(0) {
				fail("the element `${el}` has no content. Leave out `{@render children()}`.")
			} else if kids and count(got.parts) != Ok(1) {
				fail("a static element shows its content one time. Write `{@render children()}` once.")
			} else {
				Ok({ uses: script.uses, form: Copy(got.parts) })
			}
		} else {
			names = script.props.map(|p| p.name)
			Ok({ uses: ["import ${name}"], form: Tag(name, props.keep_if(|p| names.contains(p))) })
		}
	}

	## The text before and after the content of an element with these values.
	expand : Ready, List((Str, Value)) -> (Str, Str)
	expand = |ready, vals|
		match ready.form {
			Copy(parts) => {
				got = write({ open: "", close: "", after: Bool.False }, parts, vals)
				(got.open, got.close)
			}
			Tag(name, props) => {
				given = vals.keep_if(|(k, _)| props.contains(k)).map(|(k, v)| " ${k}={${v.roc}}")
				("<${name}${Str.join_with(given, "")}>", "</${name}>")
			}
		}

	## A value that is a text.
	str : Str -> Value
	str = |s| { raw: s, html: Element.markup(s), roc: Front.str(s.to_utf8()) }

	## A value that is a number.
	num : U64 -> Value
	num = |n| { raw: n.to_str(), html: n.to_str(), roc: n.to_str() }

	## Text as markup, also in a value in `'`.
	markup : Str -> Str
	markup = |s| {
		b = s.to_utf8()
		Out.text(Out.all(Out.empty, { bytes: b, pos: b.map(|_| Out.gen) }, Text)).replace_each("'", "&#39;")
	}
}

lossy : List(U8) -> Str
lossy = |b| Str.from_utf8_lossy(b)

## "`a`, `b` and `c`".
ticks : List(Str) -> Str
ticks = |names| {
	all = names.map(|n| "`${n}`")
	match all {
		[] => ""
		[one] => one
		[.. as init, last] => "${Str.join_with(init, ", ")} and ${last}"
	}
}

# ---- the file ----

## The text of the Roc scripts of a `.boink` file, and the file without them.
split : Str -> { script : Str, markup : Str }
split = |text| {
	var $script = ""
	var $markup = ""
	var $rest = text
	while $rest != "" {
		match $rest.split_first("<script") {
			Ok(cut) => {
				(tag, body) =
					match cut.after.split_first(">") {
						Ok(p) => (p.before, p.after)
						Err(_) => (cut.after, "")
					}
				if tag.contains("lang=\"roc\"") {
					(code, end) =
						match body.split_first("</script>") {
							Ok(p) => (p.before, p.after)
							Err(_) => (body, "")
						}
					$script = "${$script}${code}\n"
					$markup = "${$markup}${cut.before}"
					$rest = end
				} else {
					$markup = "${$markup}${cut.before}<script"
					$rest = cut.after
				}
			}
			Err(_) => {
				$markup = "${$markup}${$rest}"
				$rest = ""
			}
		}
	}
	{ script: $script, markup: $markup }
}

## The markup without its comments.
no_comments : Str -> Str
no_comments = |text|
	text.split_on("<!--").fold_with_index(
		"",
		|acc, part, i|
			if i == 0 {
				part
			} else {
				acc.concat((part.split_first("-->") |> Try.map_ok(|p| p.after)) ?? "")
			},
	)

## The `import` lines and the fields of `Props`. Other Roc is an error for a static element.
read_script : Str, Bool -> Try({ uses : List(Str), props : List({ name : Str, optional : Bool }) }, Str)
read_script = |text, static| {
	b = text.to_utf8()
	var $uses = []
	var $props = []
	var $p = 0
	while $p < b.len() {
		end = find(b, $p, '\n')
		line = lossy(b.sublist({ start: $p, len: end - $p }))
		word = line.trim()
		if is_props(line) {
			open = find(b, $p, '{')
			between = lossy(b.sublist({ start: $p + 5, len: open - $p - 5 })).trim()
			close = Hole.close(b, open + 1, b.len()) ?? b.len()
			if between != ":" or close == b.len() {
				return Err("the plugin reads the names of the props here. Write `Props : { ... }` with the fields in the braces.")
			}
			$props = fields(b.sublist({ start: open + 1, len: close - open - 1 }))
			$p = close + 1
		} else {
			if static and word.starts_with("import ") {
				$uses = $uses.append(word)
			} else if static and word != "" and !word.starts_with("#") {
				return Err("`${word}` needs the component at run time. The script of a static element has `Props` and `import` lines only. Give this element as `Use`.")
			}
			$p = end + 1
		}
	}
	Ok({ uses: $uses, props: $props })
}

## A line that starts the type `Props`.
is_props : Str -> Bool
is_props = |line| {
	rest = line.drop_prefix("Props").trim()
	line.starts_with("Props") and (rest == "" or rest.starts_with(":"))
}

## The offset of the first `c` from `i`, or the end.
find : List(U8), U64, U8 -> U64
find = |b, i, c| {
	var $p = i
	while $p < b.len() and b.get($p) != Ok(c) {
		$p = $p + 1
	}
	$p
}

## The fields of a record type: the text between its braces.
fields : List(U8) -> List({ name : Str, optional : Bool })
fields = |b| {
	var $out = []
	var $name = []
	var $in_name = Bool.True
	var $depth = 0.U64
	var $p = 0
	while $p < b.len() {
		c = b.get($p) ?? 0
		if c == '#' {
			$p = find(b, $p, '\n')
		} else if c == '(' or c == '[' or c == '{' {
			$depth = $depth + 1
		} else if c == ')' or c == ']' or c == '}' {
			$depth = if ($depth > 0) $depth - 1 else 0
		} else if $depth == 0 and c == ',' {
			$in_name = Bool.True
			$name = []
		} else if $in_name and c == ':' {
			field = lossy($name).trim()
			$out = $out.append({ name: field.drop_suffix("?").trim(), optional: field.ends_with("?") })
			$in_name = Bool.False
		} else if $in_name {
			$name = $name.append(c)
		}
		$p = $p + 1
	}
	$out
}

# ---- the markup of a static element ----

## The markup, the props of the element, and what it takes, for a message.
Src : { b : List(U8), props : List(Str), takes : Str }

## The parts from `i` to the end, or to the `{:` or `{/` of an open `{#if}`.
read_parts : Src, U64 -> Try({ parts : List(Element.Part), next : U64 }, Str)
read_parts = |src, i| {
	b = src.b
	var $out = []
	var $from = i
	var $p = i
	var $go = Bool.True
	while $go and $p < b.len() {
		next = b.get($p + 1) ?? 0
		if b.get($p) == Ok('<') and is_alpha(next) {
			got = read_tag(src, $p)?
			$out = $out.concat(lit(b, $from, $p)).concat(got.parts)
			$p = got.next
			$from = $p
		} else if b.get($p) != Ok('{') {
			$p = $p + 1
		} else if next == ':' or next == '/' {
			$go = Bool.False
		} else {
			$out = $out.concat(lit(b, $from, $p))
			(hole, end) = read_hole(b, $p)?
			if hole.starts_with("#if ") {
				got = read_if(src, hole, end)?
				$out = $out.append(If(got.branches))
				$p = got.next
			} else {
				$out = $out.append(
					if hole == "@render children()" {
						Kids
					} else {
						Val(known(src, hole)?)
					},
				)
				$p = end
			}
			$from = $p
		}
	}
	Ok({ parts: $out.concat(lit(b, $from, $p)), next: $p })
}

## The branches of an `{#if}`, whose first hole is read already.
read_if : Src, Str, U64 -> Try({ branches : List({ test : [Is(Str, Str), Not(Str, Str), Else], parts : List(Element.Part) }), next : U64 }, Str)
read_if = |src, first, start| {
	var $branches = []
	var $hole = first
	var $p = start
	while $hole != "/if" {
		test =
			if $hole == ":else" {
				Else
			} else if $hole.starts_with("#if ") {
				read_test(src, $hole, $hole.drop_prefix("#if "))?
			} else if $hole.starts_with(":else if ") {
				read_test(src, $hole, $hole.drop_prefix(":else if "))?
			} else {
				return Err(unknown(src, $hole))
			}
		got = read_parts(src, $p)?
		$branches = $branches.append({ test, parts: got.parts })
		if got.next >= src.b.len() {
			return Err("`{${first}}` has no `{/if}`.")
		}
		(hole, end) = read_hole(src.b, got.next)?
		$hole = hole
		$p = end
	}
	Ok({ branches: $branches, next: $p })
}

## `prop == literal` or `prop != literal`, where the literal is a string or an integer.
read_test : Src, Str, Str -> Try([Is(Str, Str), Not(Str, Str), Else], Str)
read_test = |src, hole, cond| {
	b = cond.trim().to_utf8()
	n = b.find_first_index(|c| c == '=' or c == '!' or c == ' ') ?? b.len()
	prop = lossy(b.take_first(n))
	rest = lossy(b.drop_first(n)).trim()
	value = rest.to_utf8().drop_first(2)
	text = lossy(value).trim()
	inner = text.drop_prefix("\"").drop_suffix("\"")
	quoted = text.count_utf8_bytes() >= 2 and text.starts_with("\"") and text.ends_with("\"") and !inner.to_utf8().any(|c| c == '"' or c == '\\' or c == '$')
	number = !text.is_empty() and text.to_utf8().all(|c| c >= '0' and c <= '9')
	if !src.props.contains(prop) or !(quoted or number) {
		Err(unknown(src, hole))
	} else if rest.starts_with("==") {
		Ok(Is(prop, inner))
	} else if rest.starts_with("!=") {
		Ok(Not(prop, inner))
	} else {
		Err(unknown(src, hole))
	}
}

## A tag from its `<` to after its `>`; for `<style>` and `<script>`, to after the end tag.
read_tag : Src, U64 -> Try({ parts : List(Element.Part), next : U64 }, Str)
read_tag = |src, i| {
	b = src.b
	component = is_upper(b.get(i + 1) ?? 0)
	var $out = []
	var $from = i
	var $p = i
	var $quote = 0.U8
	# The start of the attribute at `$p`.
	var $attr = i
	while $p < b.len() and !($quote == 0 and b.get($p) == Ok('>')) {
		c = b.get($p) ?? 0
		if c == '{' {
			(hole, end) = read_hole(b, $p)?
			prop = known(src, hole)?
			whole = $quote == 0 or (b.get($p - 1) == Ok($quote) and b.get(end) == Ok($quote))
			name = lossy(b.sublist({ start: $attr, len: find(b, $attr, '=') - $attr }))
			if is_directive(name) or (component and !whole) {
				return Err(unknown(src, hole))
			}
			if component and $quote != 0 {
				$out = $out.concat(lit(b, $from, $p - 1)).append(Arg(prop))
				$quote = 0
				$p = end + 1
			} else {
				part = if (component) Arg(prop) else if ($quote == 0) Attr(prop) else Val(prop)
				$out = $out.concat(lit(b, $from, $p)).append(part)
				$p = end
			}
			$from = $p
		} else {
			if $quote != 0 {
				$quote = if (c == $quote) 0 else $quote
			} else if (c == '"' or c == '\'') and b.get($p - 1) == Ok('=') {
				$quote = c
			} else if is_ws(c) {
				$attr = $p + 1
			}
			$p = $p + 1
		}
	}
	end =
		if at(b, i, "<style") {
			past(b, $p, "</style>")
		} else if at(b, i, "<script") {
			past(b, $p, "</script>")
		} else {
			$p + 1
		}
	Ok({ parts: $out.concat(lit(b, $from, end)), next: end })
}

## `on...`, or a name with a `:` or `|`: boink reads its value as code, not as text.
is_directive : Str -> Bool
is_directive = |name| {
	b = name.to_utf8()
	name.contains(":") or name.contains("|") or (name.starts_with("on") and is_alpha(b.get(2) ?? 'a'))
}

## The text of the hole at `i` (a `{`), and the offset after its `}`.
read_hole : List(U8), U64 -> Try((Str, U64), Str)
read_hole = |b, i|
	# `Hole.close` reads a `#` as a comment, so it starts after the one of `{#if`.
	match Hole.close(b, if (b.get(i + 1) == Ok('#')) i + 2 else i + 1, b.len()) {
		Ok(c) => Ok((lossy(b.sublist({ start: i + 1, len: c - i - 1 })).trim(), c + 1))
		Err(_) => Err("`${lossy(b.drop_first(i).take_first(12))}` has no `}`.")
	}

## The prop that a hole names.
known : Src, Str -> Try(Str, Str)
known = |src, hole| if (src.props.contains(hole)) Ok(hole) else Err(unknown(src, hole))

unknown : Src, Str -> Str
unknown = |src, hole| {
	takes = if (src.takes == "") "" else " A static element takes ${src.takes}."
	"`{${hole}}` is not a value that is known at build time.${takes} Give this element as `Use`."
}

## The bytes `s..e` as a part, or none.
lit : List(U8), U64, U64 -> List(Element.Part)
lit = |b, s, e| if (s >= e) [] else [Lit(lossy(b.sublist({ start: s, len: e - s })))]

at : List(U8), U64, Str -> Bool
at = |b, i, word| {
	w = word.to_utf8()
	b.sublist({ start: i, len: w.len() }) == w
}

## The offset after the first `word` from `i`, or the end.
past : List(U8), U64, Str -> U64
past = |b, i, word| {
	var $p = i
	while $p < b.len() and !at(b, $p, word) {
		$p = $p + 1
	}
	if ($p < b.len()) $p + word.count_utf8_bytes() else b.len()
}

is_ws : U8 -> Bool
is_ws = |c| c == ' ' or c == '\t' or c == '\n' or c == '\r'

is_upper : U8 -> Bool
is_upper = |c| c >= 'A' and c <= 'Z'

is_alpha : U8 -> Bool
is_alpha = |c| is_upper(c) or (c >= 'a' and c <= 'z')

## How many times the parts show the content, when each way through the `{#if}`s has the same
## number.
count : List(Element.Part) -> Try(U64, [Uneven])
count = |parts| {
	var $n = 0
	for p in parts {
		match p {
			Kids => {
				$n = $n + 1
			}
			If(branches) => {
				has_else = branches.any(|x| x.test == Else)
				counts = branches.map(|x| count(x.parts)).concat(if (has_else) [] else [Ok(0)])
				first = counts.first() ?? Ok(0)
				if counts.any(|c| c != first) {
					return Err(Uneven)
				}
				$n = $n + first?
			}
			_ => {}
		}
	}
	Ok($n)
}

## The parts as text, on the side of the content where they stand.
write : { open : Str, close : Str, after : Bool }, List(Element.Part), List((Str, Element.Value)) -> { open : Str, close : Str, after : Bool }
write = |w0, parts, vals| {
	get = |name| (vals.find_first(|(k, _)| k == name) |> Try.map_ok(|(_, v)| v)) ?? Element.str("")
	put = |w, s| if (w.after) { ..w, close: w.close.concat(s) } else { ..w, open: w.open.concat(s) }
	parts.fold(
		w0,
		|w, p|
			match p {
				Lit(s) => put(w, s)
				Val(name) => put(w, get(name).html)
				Attr(name) => put(w, "\"${get(name).html}\"")
				Arg(name) => put(w, "{${get(name).roc}}")
				Kids => { ..w, after: Bool.True }
				If(branches) => {
					taken = branches.find_first(
						|x|
							match x.test {
								Is(name, value) => get(name).raw == value
								Not(name, value) => get(name).raw != value
								Else => Bool.True
							},
					)
					match taken {
						Ok(x) => write(w, x.parts, vals)
						Err(_) => w
					}
				}
			},
	)
}

# ---- tests ----

## A static component with these scripts and markup, for an element with the props `id` and
## `level`: the text of the element with the content `*`, or the error.
try : Str, Str -> Str
try = |script, body|
	match Element.read(Static("X", "<script lang=\"roc\" component>\n${script}\n</script>\n\n${body}\n"), "h2", ["level", "id"], Bool.True) {
		Ok(r) => {
			(open, close) = Element.expand(r, [("level", Element.num(2)), ("id", Element.str("a{\"&$"))])
			"${Str.join_with(r.uses, ";")}|${open}*${close}"
		}
		Err(e) => e
	}

# A value in an attribute, in a quoted value, in text and in a component tag; the `import` lines.
expect
	try("import Tabs\n# Roc\nProps : { id : Str, level : U64 }", "<!-- {no} -->\n<h2 id={id} title='x {id}'>{id} <!-- --><Tabs id={id} n=\"{level}\" />{@render children()}</h2>")
		== "import Tabs|<h2 id=\"a&#123;&quot;&amp;$\" title='x a&#123;&quot;&amp;$'>a&#123;&quot;&amp;$ <Tabs id={\"a{\\\"&\\$\"} n={2} />*</h2>"

# `{#if}`: a true test, `{:else if}` and `{:else}`; the content once in each branch; nested.
expect try("", "{#if level == 1}<b>{@render children()}</b>{:else if id != \"\"}<i>{#if level == 2}2{/if}{@render children()}</i>{:else}{@render children()}{/if}") == "|<i>2*</i>"
expect try("", "<p>{#if level != 2}a{:else}b{/if}{@render children()}</p>") == "|<p>b*</p>"

# The errors.
expect try("", "<p>{id.concat(id)}</p>") == "X.boink: `{id.concat(id)}` is not a value that is known at build time. A static element takes `level`, `id` and `{@render children()}`. Give this element as `Use`."
expect try("", "<p onclick={id}>{@render children()}</p>").contains("`{id}` is not a value")
expect try("", "{#if level > 1}a{/if}{@render children()}").contains("`{#if level > 1}` is not a value")
expect try("", "{#if level == 1}{@render children()}{/if}") == "X.boink: a static element shows its content one time. Write `{@render children()}` once."
expect try("Props : {\n\tid : Str, # the id\n\tcolour : List({ a : Str }),\n}", "") == "X.boink: `Props` has `colour`. The element `h2` gives `level` and `id`."
expect try("Binds : { n : U64 }", "").starts_with("X.boink: `Binds : { n : U64 }` needs the component at run time.")

# `Use` gives the props that the component names; an optional prop of its own is allowed.
expect
	match Element.read(Use("X", "<script lang=\"roc\" component>\nProps : { id : Str, size ?: U64 }\nf = |x| x\n</script>\n<p>{f(id)}</p>"), "h2", ["level", "id"], Bool.True) {
		Ok(r) => r.uses == ["import X"] and Element.expand(r, [("level", Element.num(2)), ("id", Element.str("a"))]) == ("<X id={\"a\"}>", "</X>")
		Err(_) => Bool.False
	}
