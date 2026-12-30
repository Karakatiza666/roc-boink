import core.TestHost
import Step

## The page as the native runner sees it (docs/BOINK_SPECS.md 5): the
## elements of `TestHost.dom` in document order, with their ARIA roles,
## accessible names and visibility, and the locators of a spec.
##
## The rules follow what the web runner's Playwright engines do, simplified:
##
## - role: the `role` attribute, else the implicit role of the tag (`button`,
##   `a[href]` link, `input` by type, `h1`-`h6` heading, lists, tables, form
##   parts, landmarks);
## - accessible name: `aria-labelledby`, `aria-label`, then for a form field
##   its `<label>` (by `for` or around it), `title` and `placeholder`; for an
##   `input` button its `value`; for an image its `alt`; for roles named from
##   content (button, link, heading, cell, option, ...) the text; then `title`.
##   Spaces are collapsed and trimmed, and a name matches exactly;
## - visible: no `hidden` attribute, no `display: none` style, no
##   `<input type="hidden">`, on the element and its ancestors;
## - a role locator finds visible elements only (Playwright leaves hidden
##   ones out), the other locators find all.
Dom :: { elems : List(Dom.Elem), at : Dict(U64, Dom.Elem), subs : List(Dom.Sub) }.{

	## An element: its identity, tag, attributes, the names of those the app
	## writes as DOM properties (`TestHost.Node`), style properties, children,
	## the identities of its ancestors (outermost first), and its place among
	## the elements of its parent.
	Elem : { node : U64, tag : Str, attrs : List((Str, Str)), props : List(Str), styles : List((Str, Str)), children : List(TestHost.Node), up : List(U64), index : U64, siblings : U64 }

	## A mounted subscription: identity, kind and argument (`View.Sub`).
	Sub : { node : U64, kind : Str, arg : Str }

	## The page of a host.
	of : TestHost(s) -> Dom
	of = |h| {
		top = TestHost.dom(h)
		elems = flatten(top, [])
		{ elems, at: elems.fold(Dict.empty(), |d, e| d.insert(e.node, e)), subs: subs_of(top) }
	}

	## The subscriptions, in document order.
	subscriptions : Dom -> List(Dom.Sub)
	subscriptions = |d| d.subs

	## The elements, in document order.
	all : Dom -> List(Dom.Elem)
	all = |d| d.elems

	get : Dom, U64 -> Try(Dom.Elem, [Gone])
	get = |d, node| d.at.get(node).map_err(|_| Gone)

	## The parent element, or `Err(Top)`.
	parent : Dom, Dom.Elem -> Try(Dom.Elem, [Top])
	parent = |d, e|
		match e.up.last() {
			Ok(p) => d.at.get(p).map_err(|_| Top)
			Err(_) => Err(Top)
		}

	## The ancestors, nearest first.
	ancestors : Dom, Dom.Elem -> List(Dom.Elem)
	ancestors = |d, e| e.up.rev().keep_oks(|n| d.at.get(n))

	## The descendants, in document order.
	descendants : Dom, Dom.Elem -> List(Dom.Elem)
	descendants = |d, e| d.elems.keep_if(|x| x.up.contains(e.node))

	## The value of attribute `name`.
	attr : Dom.Elem, Str -> Try(Str, [NoAttr])
	attr = |e, key|
		match e.attrs.find_first(|(n, _)| n == key) {
			Ok((_, v)) => Ok(v)
			Err(_) => Err(NoAttr)
		}

	has_attr : Dom.Elem, Str -> Bool
	has_attr = |e, key| e.attrs.any(|(n, _)| n == key)

	## The `type` of an `input`, lower case; "text" when there is none.
	input_type : Dom.Elem -> Str
	input_type = |e| (Dom.attr(e, "type") ?? "text").with_ascii_lowercased()

	## The text content: the texts of all descendants, as written.
	text : Dom.Elem -> Str
	text = |e| text_of(e.children)

	## Spaces, tabs and newlines collapsed to one space, and trimmed.
	normalize : Str -> Str
	normalize = |s| Str.join_with(s.replace_each("\n", " ").replace_each("\t", " ").replace_each("\r", " ").split_on(" ").keep_if(|w| !w.is_empty()), " ")

	## Visible: no `hidden`, no `display: none`, not a hidden input, here or above.
	visible : Dom, Dom.Elem -> Bool
	visible = |d, e| [e].concat(Dom.ancestors(d, e)).all(|x| !hides(x))

	## Disabled: a form control with `disabled`, or inside a disabled `fieldset`.
	disabled : Dom, Dom.Elem -> Bool
	disabled = |d, e|
		if ["button", "input", "select", "textarea", "option", "optgroup", "fieldset"].contains(e.tag) {
			Dom.has_attr(e, "disabled") or Dom.ancestors(d, e).any(|a| a.tag == "fieldset" and Dom.has_attr(a, "disabled"))
		} else {
			Bool.False
		}

	## A field that takes text: `textarea`, or an `input` of a text type.
	is_text_field : Dom.Elem -> Bool
	is_text_field = |e| e.tag == "textarea" or (e.tag == "input" and ["text", "search", "email", "url", "tel", "password", "number"].contains(Dom.input_type(e)))

	## A checkbox or a radio button.
	is_toggle : Dom.Elem -> Bool
	is_toggle = |e| e.tag == "input" and ["checkbox", "radio"].contains(Dom.input_type(e))

	## Can take the focus.
	focusable : Dom, Dom.Elem -> Bool
	focusable = |d, e| {
		native = ["button", "select", "textarea"].contains(e.tag) or (e.tag == "input" and Dom.input_type(e) != "hidden") or (e.tag == "a" and Dom.has_attr(e, "href"))
		(native and !Dom.disabled(d, e)) or Dom.has_attr(e, "tabindex") or Dom.has_attr(e, "contenteditable")
	}

	## A button that submits its form: `button` with no type or type submit,
	## `input` of type submit or image.
	is_submit : Dom.Elem -> Bool
	is_submit = |e|
		(e.tag == "button" and (Dom.attr(e, "type") ?? "submit").with_ascii_lowercased() == "submit") or (e.tag == "input" and ["submit", "image"].contains(Dom.input_type(e)))

	## The `form` around an element (or the element itself).
	form_of : Dom, Dom.Elem -> Try(Dom.Elem, [NoForm])
	form_of = |d, e|
		if e.tag == "form" {
			Ok(e)
		} else {
			Dom.ancestors(d, e).find_first(|a| a.tag == "form").map_err(|_| NoForm)
		}

	## The field a `label` is for: by `for`, or the first field inside it.
	labelled : Dom, Dom.Elem -> Try(Dom.Elem, [NoField])
	labelled = |d, label|
		match Dom.attr(label, "for") {
			Ok(id) => d.elems.find_first(|x| Dom.attr(x, "id") == Ok(id)).map_err(|_| NoField)
			Err(_) => Dom.descendants(d, label).find_first(is_labelable).map_err(|_| NoField)
		}

	# ------------------------------------------------------------ roles

	## The role: explicit (the first word of `role`), else implicit; "" for none.
	role_of : Dom, Dom.Elem -> Str
	role_of = |d, e|
		match Dom.attr(e, "role") {
			Ok(r) if !Dom.normalize(r).is_empty() => Dom.normalize(r).split_on(" ").first() ?? ""
			_ => implicit_role(d, e)
		}

	## The accessible name.
	name_of : Dom, Dom.Elem -> Str
	name_of = |d, e| {
		by_ids = (Dom.attr(e, "aria-labelledby") ?? "").split_on(" ").keep_if(|w| !w.is_empty())
		label = Dom.normalize(Dom.attr(e, "aria-label") ?? "")
		if !by_ids.is_empty() {
			labelledby_name(d, by_ids)
		} else if !label.is_empty() {
			label
		} else {
			first_of([
				|_| if (is_labelable(e)) labels_of(d, e) else "",
				|_| if (e.tag == "input" and ["button", "submit", "reset"].contains(Dom.input_type(e))) Dom.attr(e, "value") ?? default_button(Dom.input_type(e)) else "",
				|_| if (e.tag == "img" or (e.tag == "input" and Dom.input_type(e) == "image")) Dom.attr(e, "alt") ?? "" else "",
				|_| if (from_content(Dom.role_of(d, e))) content_name(d, e) else "",
				|_| Dom.attr(e, "title") ?? "",
				|_| if (is_labelable(e)) Dom.attr(e, "placeholder") ?? "" else "",
			])
		}
	}

	# ------------------------------------------------------------ locators

	## The elements a locator kind finds, in document order (`:nth` not applied).
	find : Dom, Step.By -> List(Dom.Elem)
	find = |d, by|
		match by {
			Role({ role: want_role, name: want_name }) => d.elems.keep_if(|e| Dom.role_of(d, e) == want_role and Dom.visible(d, e) and !hidden_from_a11y(d, e) and Dom.name_of(d, e) == Dom.normalize(want_name))
			Label(t) => d.elems.keep_if(|e| has_label(d, e, Dom.normalize(t)))
			Text(t) => {
				want = Dom.normalize(t)
				hits = d.elems.keep_if(|e| Dom.normalize(Dom.text(e)) == want)
				# The deepest: an element is left out when one inside it matches too.
				hits.keep_if(|e| !hits.any(|x| x.up.contains(e.node)))
			}
			TestId(t) => d.elems.keep_if(|e| Dom.attr(e, "data-testid") == Ok(t))
			Css(sel) =>
				match parse_css(sel) {
					Ok(chain) => d.elems.keep_if(|e| css_matches(d, chain, e))
					Err(_) => []
				}
		}

	## The one element a locator names: with `:nth K` match K (zero-based),
	## else the only match. `Err` says why there is none.
	resolve : Dom, Step.Loc -> Try(Dom.Elem, Str)
	resolve = |d, loc| {
		bad_css = match loc.by {
			Css(sel) =>
				match parse_css(sel) {
					Ok(_) => Ok({})
					Err(why) => Err(why)
				}
			_ => Ok({})
		}
		match bad_css {
			Err(why) => return Err(why)
			Ok(_) => {}
		}
		found = Dom.find(d, loc.by)
		match loc.nth {
			Unique =>
				match found {
					[e] => Ok(e)
					[] => Err("no element matches")
					_ => Err("${found.len().to_str()} elements match; add :nth K")
				}
			Nth(k) =>
				match found.get(k) {
					Ok(e) => Ok(e)
					Err(_) => Err("no match ${k.to_str()} (zero-based): ${found.len().to_str()} element(s) match")
				}
		}
	}
}

# ---------------------------------------------------------------- flatten

flatten : List(TestHost.Node), List(U64) -> List(Dom.Elem)
flatten = |nodes, up| {
	els = nodes.keep_oks(
		|n|
			match n {
				El(e) => Ok(e)
				_ => Err(NotEl)
			},
	)
	count = els.len()
	els.fold(
		{ out: [], i: 0 },
		|acc, e| {
			me = { node: e.node, tag: e.tag, attrs: e.attrs, props: e.props, styles: e.styles, children: e.children, up, index: acc.i, siblings: count }
			{ out: acc.out.append(me).concat(flatten(e.children, up.append(e.node))), i: acc.i + 1 }
		},
	).out
}

subs_of : List(TestHost.Node) -> List(Dom.Sub)
subs_of = |nodes|
	nodes.fold(
		[],
		|acc, n|
			match n {
				Sub(x) => acc.append(x)
				El(e) => acc.concat(subs_of(e.children))
				Text(_) => acc
			},
	)

text_of : List(TestHost.Node) -> Str
text_of = |nodes|
	nodes.fold(
		"",
		|acc, n|
			match n {
				Text(t) => Str.concat(acc, t)
				El(e) => Str.concat(acc, text_of(e.children))
				Sub(_) => acc
			},
	)

hides : Dom.Elem -> Bool
hides = |e|
	Dom.has_attr(e, "hidden") or (e.tag == "input" and Dom.input_type(e) == "hidden") or e.styles.any(|(n, v)| n == "display" and Dom.normalize(v) == "none")

hidden_from_a11y : Dom, Dom.Elem -> Bool
hidden_from_a11y = |d, e| [e].concat(Dom.ancestors(d, e)).any(|x| Dom.attr(x, "aria-hidden") == Ok("true"))

# ---------------------------------------------------------------- roles

implicit_role : Dom, Dom.Elem -> Str
implicit_role = |d, e|
	match e.tag {
		"a" | "area" => if (Dom.has_attr(e, "href")) "link" else ""
		"article" => "article"
		"aside" => "complementary"
		"button" => "button"
		"dialog" => "dialog"
		"details" | "fieldset" => "group"
		"footer" => if (in_section(d, e)) "" else "contentinfo"
		"form" => "form"
		"h1" | "h2" | "h3" | "h4" | "h5" | "h6" => "heading"
		"header" => if (in_section(d, e)) "" else "banner"
		"hr" => "separator"
		"img" => if (Dom.attr(e, "alt") == Ok("")) "presentation" else "img"
		"input" =>
			match Dom.input_type(e) {
				"button" | "submit" | "reset" | "image" => "button"
				"checkbox" => "checkbox"
				"radio" => "radio"
				"range" => "slider"
				"number" => "spinbutton"
				"search" => "searchbox"
				"text" | "email" | "tel" | "url" => "textbox"
				_ => ""
			}
		"li" => "listitem"
		"main" => "main"
		"menu" | "ol" | "ul" => "list"
		"meter" => "meter"
		"nav" => "navigation"
		"option" => "option"
		"output" => "status"
		"p" => "paragraph"
		"progress" => "progressbar"
		"search" => "search"
		"section" => if (section_named(d, e)) "region" else ""
		"select" => if (Dom.has_attr(e, "multiple") or (U64.from_str(Dom.attr(e, "size") ?? "0") ?? 0) > 1) "listbox" else "combobox"
		"table" => "table"
		"tbody" | "tfoot" | "thead" => "rowgroup"
		"td" => "cell"
		"textarea" => "textbox"
		"th" => "columnheader"
		"tr" => "row"
		_ => ""
	}

# The name of the elements with the ids `ids` (`aria-labelledby`), from their content.
labelledby_name : Dom, List(Str) -> Str
labelledby_name = |d, ids| Dom.normalize(Str.join_with(ids.map(|id| d.elems.find_first(|x| Dom.attr(x, "id") == Ok(id)).map_ok(|x| content_name(d, x)) ?? ""), " "))

# A `section` is a region when its author names it: `aria-labelledby`, `aria-label` or `title`
# (its content never names it). Not `Dom.name_of`, which asks for the role, so it would come
# back here with no end.
section_named : Dom, Dom.Elem -> Bool
section_named = |d, e| {
	by_ids = (Dom.attr(e, "aria-labelledby") ?? "").split_on(" ").keep_if(|w| !w.is_empty())
	named = |text| !Dom.normalize(text).is_empty()
	named(labelledby_name(d, by_ids)) or named(Dom.attr(e, "aria-label") ?? "") or named(Dom.attr(e, "title") ?? "")
}

# A `header` or `footer` inside sectioning content is no landmark.
in_section : Dom, Dom.Elem -> Bool
in_section = |d, e| Dom.ancestors(d, e).any(|a| ["article", "aside", "main", "nav", "section"].contains(a.tag))

# Roles whose name comes from their content.
from_content : Str -> Bool
from_content = |r|
	[
		"button",
		"cell",
		"checkbox",
		"columnheader",
		"gridcell",
		"heading",
		"link",
		"menuitem",
		"menuitemcheckbox",
		"menuitemradio",
		"option",
		"radio",
		"row",
		"rowheader",
		"switch",
		"tab",
		"tooltip",
		"treeitem",
	].contains(r)

default_button : Str -> Str
default_button = |t|
	match t {
		"submit" => "Submit"
		"reset" => "Reset"
		_ => ""
	}

is_labelable : Dom.Elem -> Bool
is_labelable = |e| ["select", "textarea", "meter", "output", "progress"].contains(e.tag) or (e.tag == "input" and Dom.input_type(e) != "hidden")

# The texts of the labels of a field: by `for`, and the label around it.
labels_of : Dom, Dom.Elem -> Str
labels_of = |d, e| {
	by_for = match Dom.attr(e, "id") {
		Ok(id) => d.elems.keep_if(|l| l.tag == "label" and Dom.attr(l, "for") == Ok(id))
		Err(_) => []
	}
	around = Dom.ancestors(d, e).keep_if(|a| a.tag == "label" and !Dom.has_attr(a, "for"))
	Dom.normalize(Str.join_with(by_for.concat(around).map(|l| content_name(d, l)), " "))
}

# The name from content: texts, a child's `aria-label` or an image's `alt` in
# its place; hidden children left out.
content_name : Dom, Dom.Elem -> Str
content_name = |d, e| Dom.normalize(content_of(d, e.children))

content_of : Dom, List(TestHost.Node) -> Str
content_of = |d, nodes|
	nodes.fold(
		"",
		|acc, n|
			match n {
				Text(t) => Str.concat(acc, t)
				Sub(_) => acc
				El(c) =>
					match d.at.get(c.node) {
						Ok(x) if hides(x) or Dom.attr(x, "aria-hidden") == Ok("true") => acc
						Ok(x) =>
							match Dom.attr(x, "aria-label") {
								Ok(l) if !Dom.normalize(l).is_empty() => "${acc} ${l} "
								_ => if (x.tag == "img") "${acc} ${Dom.attr(x, "alt") ?? ""} " else Str.concat(acc, content_of(d, c.children))
							}
						Err(_) => acc
					}
			},
	)

first_of : List(({} -> Str)) -> Str
first_of = |fs|
	fs.fold(
		"",
		|acc, f|
			if acc.is_empty() {
				Dom.normalize(f({}))
			} else {
				acc
			},
	)

# A label locator: `aria-label`, `aria-labelledby` or a `<label>` of the field.
has_label : Dom, Dom.Elem, Str -> Bool
has_label = |d, e, want| {
	aria = Dom.normalize(Dom.attr(e, "aria-label") ?? "") == want
	by_ids = Dom.has_attr(e, "aria-labelledby") and Dom.name_of(d, e) == want
	aria or by_ids or (is_labelable(e) and labels_of(d, e) == want)
}

# ---------------------------------------------------------------- CSS

# A compound: tag, id, classes, attribute tests, pseudo-classes.
Compound : { tag : Str, id : Str, classes : List(Str), attrs : List((Str, [Any, Eq(Str)])), pseudo : List([First, Last, Nth(U64)]) }

# Compounds with the combinator before each (`Desc` for the first).
Css : List((Comb, Compound))

Comb : [Desc, Child]

# The selectors this runner reads: `tag`, `#id`, `.class`, `[attr]`,
# `[attr=v]`, `[attr="v"]`, `:first-child`, `:last-child`, `:nth-child(N)`,
# joined by a space (descendant) or `>` (child). A quoted value has no space.
parse_css : Str -> Try(Css, Str)
parse_css = |sel| {
	words = sel.replace_each(">", " > ").split_on(" ").keep_if(|w| !w.is_empty())
	var $out = []
	var $comb = Desc
	for w in words {
		if w == ">" {
			if $out.is_empty() or $comb == Child {
				return Err("bad CSS selector \"${sel}\": > needs a compound on each side")
			}
			$comb = Child
		} else {
			c = parse_compound(w) ? |why| "bad CSS selector \"${sel}\": ${why}"
			$out = $out.append(($comb, c))
			$comb = Desc
		}
	}
	if $out.is_empty() or $comb == Child {
		Err("bad CSS selector \"${sel}\"")
	} else {
		Ok($out)
	}
}

parse_compound : Str -> Try(Compound, Str)
parse_compound = |w| {
	bytes = w.to_utf8()
	var $c = { tag: "", id: "", classes: [], attrs: [], pseudo: [] }
	var $i = 0.U64
	# The tag: up to the first # . [ or :
	tag_end = find_from(bytes, 0, |b| b == '#' or b == '.' or b == '[' or b == ':')
	$c = { ..$c, tag: slice(bytes, 0, tag_end).with_ascii_lowercased() }
	$i = tag_end
	while $i < bytes.len() {
		b = bytes.get($i) ?? 0
		if b == '#' or b == '.' {
			e = find_from(bytes, $i + 1, |x| x == '#' or x == '.' or x == '[' or x == ':')
			part = slice(bytes, $i + 1, e)
			if part.is_empty() {
				return Err("empty name after ${if (b == '#') "#" else "."}")
			}
			$c = if (b == '#') { ..$c, id: part } else { ..$c, classes: $c.classes.append(part) }
			$i = e
		} else if b == '[' {
			e = find_from(bytes, $i + 1, |x| x == ']')
			if e >= bytes.len() {
				return Err("[ without ]")
			}
			inner = slice(bytes, $i + 1, e)
			test = match inner.split_first("=") {
				Ok({ before, after }) => (before, Eq(after.drop_prefix("\"").drop_suffix("\"")))
				Err(_) => (inner, Any)
			}
			$c = { ..$c, attrs: $c.attrs.append(test) }
			$i = e + 1
		} else {
			# A pseudo-class.
			e = find_from(bytes, $i + 1, |x| x == '#' or x == '.' or x == '[' or x == ':')
			p = slice(bytes, $i + 1, e)
			k = if p == "first-child" {
				First
			} else if p == "last-child" {
				Last
			} else if p.starts_with("nth-child(") and p.ends_with(")") {
				n = U64.from_str(p.drop_prefix("nth-child(").drop_suffix(")")) ? |_| "nth-child takes a number"
				Nth(n)
			} else {
				return Err("the pseudo-class :${p} is not supported")
			}
			$c = { ..$c, pseudo: $c.pseudo.append(k) }
			$i = e
		}
	}
	Ok($c)
}

find_from : List(U8), U64, (U8 -> Bool) -> U64
find_from = |bytes, start, stop| {
	var $i = start
	while $i < bytes.len() and !stop(bytes.get($i) ?? 0) {
		$i = $i + 1
	}
	$i
}

slice : List(U8), U64, U64 -> Str
slice = |bytes, from, to| Str.from_utf8_lossy(bytes.sublist({ start: from, len: to - from }))

compound_matches : Compound, Dom.Elem -> Bool
compound_matches = |c, e| {
	classes = (Dom.attr(e, "class") ?? "").split_on(" ").keep_if(|k| !k.is_empty())
	tag_ok = c.tag == "" or c.tag == "*" or c.tag == e.tag
	id_ok = c.id == "" or Dom.attr(e, "id") == Ok(c.id)
	attrs_ok = c.attrs.all(
		|(n, t)|
			match t {
				Any => Dom.has_attr(e, n)
				Eq(v) => Dom.attr(e, n) == Ok(v)
			},
	)
	pseudo_ok = c.pseudo.all(
		|p|
			match p {
				First => e.index == 0
				Last => e.index + 1 == e.siblings
				Nth(n) => e.index + 1 == n
			},
	)
	tag_ok and id_ok and c.classes.all(|k| classes.contains(k)) and attrs_ok and pseudo_ok
}

# The last compound matches the element; the others its ancestors, right to left.
css_matches : Dom, Css, Dom.Elem -> Bool
css_matches = |d, chain, e|
	match chain.last() {
		Ok((comb, c)) if compound_matches(c, e) => css_up(d, chain.drop_last(1), comb, e)
		_ => Bool.False
	}

# `rest` must match above `e`; `comb` joins its last compound to `e`.
css_up : Dom, Css, Comb, Dom.Elem -> Bool
css_up = |d, rest, comb, e|
	match rest.last() {
		Err(_) => Bool.True
		Ok((comb2, c)) =>
			match comb {
				Child =>
					match Dom.parent(d, e) {
						Ok(p) if compound_matches(c, p) => css_up(d, rest.drop_last(1), comb2, p)
						_ => Bool.False
					}
				Desc => Dom.ancestors(d, e).any(|a| compound_matches(c, a) and css_up(d, rest.drop_last(1), comb2, a))
			}
	}
