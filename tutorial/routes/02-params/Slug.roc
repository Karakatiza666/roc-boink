# Lower case letters, digits and `-`.
Slug :: { text : Str }.{
	is_eq : _

	from_str : Str -> Try(Slug, [BadSlug])
	from_str = |s| {
		ok = |b| (b >= 'a' and b <= 'z') or (b >= '0' and b <= '9') or b == '-'
		if s != "" and s.to_utf8().all(ok) Ok({ text: s }) else Err(BadSlug)
	}

	to_str : Slug -> Str
	to_str = |slug| slug.text
}
