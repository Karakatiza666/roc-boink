Page(err) := { read! : {} => Try(Str, err) }.{
	find_all = |page, selector| Els.{ page, selector }
}

Els(err) := { page : Page(err), selector : Str }.{
	has_count : Els([Failed(Str), ..e]) -> Claim([Failed(Str), ..e])
	has_count = |els| Claim.{
		run!: |_| expect!(els.page, "${els.selector}x", |got| "got ${got} for ${els.selector}"),
	}
}

Claim(err) := { run! : {} => Try({}, err) }

expect! = |page, _msg, to_msg| {
	text = (page.read!)({})?
	if text == "" Ok({}) else Err(Failed(to_msg(text)))
}

evaluate! = |page, expression| {
	text = (page.read!)({})?
	if text == "abc" Err(Eval(expression)) else Ok(text)
}

step! = |page, s|
	match s {
		Count(selector) => (page.find_all(selector).has_count().run!)({}).map_err(Str.inspect).map_ok(|_| 1.U64)
		Eval(w) => {
			if evaluate!(page, "a").map_err(Str.inspect)? == w {
				return Ok(1.U64)
			}
			if evaluate!(page, "b").map_err(Str.inspect)? == w {
				return Ok(1.U64)
			}
			if evaluate!(page, "c").map_err(Str.inspect)? == w {
				return Ok(1.U64)
			}
			if evaluate!(page, "d").map_err(Str.inspect)? == w {
				return Ok(1.U64)
			}
			if evaluate!(page, "e").map_err(Str.inspect)? == w {
				return Ok(1.U64)
			}
			if evaluate!(page, "f").map_err(Str.inspect)? == w {
				return Ok(1.U64)
			}
			if evaluate!(page, "g").map_err(Str.inspect)? == w {
				return Ok(1.U64)
			}
			if evaluate!(page, "h").map_err(Str.inspect)? == w {
				return Ok(1.U64)
			}
			if evaluate!(page, "i").map_err(Str.inspect)? == w {
				return Ok(1.U64)
			}
			Ok(1.U64)
		}
	}

main! = |args| {
	n = args.len().to_str()
	page = Page.{ read!: |{}| if n == "zz" Err(Gone) else Ok("reply") }
	match step!(page, Count("a selector that is long enough to live on the heap ${n}")) {
		Err(m) => echo!(m)
		Ok(_) => echo!("ok")
	}
	Ok({})
}
