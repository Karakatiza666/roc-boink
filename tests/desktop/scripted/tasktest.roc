# Task logic with no host (docs/gpu/DESIGN.md 8.1): HTTP answers from a script,
# sleeps return at once, `read!` sees the fixed model. Output: tasktest.expected.
app [main!] { core: "../../../packages/core/main.roc" }

import core.Io

search! : Str, Io(s) => Try(List(Str), [Canceled, HttpErr([Timeout, Network(Str)]), Status(U16), BadUtf8])
search! = |q, io|
	if q.trim() == "" {
		Ok([])
	} else {
		io.sleep!(250)?
		body = io.get_text!("https://search.example.com/?q=${q}")?
		Ok(body.split_on("\n").drop_if(|l| l == ""))
	}

main! = |_args| {
	io = Io.scripted({ query: "roc" }, [
		{ method: "GET", url: "https://search.example.com/?q=roc", status: 200, body: "roc-lang\nroc-ray\n" },
		{ method: "GET", url: "https://search.example.com/?q=down", status: 503, body: "" },
	])
	a = search!("roc", io)
	b = search!("zig", io)
	c = search!("down", io)
	q = io.read!(|m| m.query)
	echo!("${Str.inspect(a)} | ${Str.inspect(b)} | ${Str.inspect(c)} | read: ${q}\n")
	Ok({})
}
