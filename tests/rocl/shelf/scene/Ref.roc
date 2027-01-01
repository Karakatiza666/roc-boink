## The name of an item, as a file writes it: `&lid`, `names.post.nth(0)`.
Ref :: { text : Str }.{
	of : Str -> Ref
	of = |text| { text: text }

	inner : Ref, Ref -> Ref
	inner = |a, b| { text: "${a.text}.${b.text}" }

	nth : Ref, U64 -> Ref
	nth = |r, i| { text: "${r.text}#${i.to_str()}" }

	show : Ref -> Str
	show = |r| r.text
}
