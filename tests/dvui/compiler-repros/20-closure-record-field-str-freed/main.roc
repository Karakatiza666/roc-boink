pair = |read!, text| { read!, text }

fail! = |read!, to_msg| {
	got = read!({})?
	Err(to_msg(got))
}

step! = |read!, text| {
	_ = if text == "" step!(read!, "") else Ok({})
	rec = pair(read!, text)
	fail!(rec.read!, |got| "got ${got} for ${rec.text}")
}

main! = |args| {
	n = args.len().to_str()
	for read! in [|{}| if n == "" Err("") else Ok("reply")] {
		match step!(read!, "a text that is long enough to live on the heap ${n}") {
			Err(msg) => echo!(msg)
			_ => {}
		}
	}
	Ok({})
}
