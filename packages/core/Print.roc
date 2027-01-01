import Io

## The print panel and PDF of the app, over the `Io` kinds 186 and 187. The macOS host does
## both. The web prints the page (`window.print()`) and makes no PDF. Blitz, DVUI, iOS and
## Android answer `NotHere`. An app with `grants` needs `Grant.print`. The calls wait, so they
## run in a task and take its `io`.
Print :: [].{

	Err : [NotGranted, NotHere(Str), Failed(Str), Canceled]

	## Open the print panel for the content of the window (the key window, else the main one).
	## `Printed` when the job went to the printer (or the user saved it as a PDF in the panel),
	## `Dismissed` when the user closed the panel. The web cannot tell the two apart: it
	## answers `Printed` when `window.print()` returns.
	page! : Io(s) => Try([Printed, Dismissed], Print.Err)
	page! = |io| page_result(io.op!(186, 0, page_mark, []))

	## The PDF of the element with this `id` attribute, as the window shows it.
	pdf! : Io(s), Str => Try(List(U8), Print.Err)
	pdf! = |io, id| pdf_result(io.op!(187, 0, pdf_text(id), []))
}

# The mark that `boink build` finds in a program that prints (zig/boink/src/grants.zig): at
# least 24 bytes, so that it is not a small string. The host ignores the text of kind 186.
page_mark : Str
page_mark = "boink:core.Print.page!.mark"

# The text of kind 187: the id. The mark goes in front and comes off again: the text is built
# at run time, so the compiler keeps the mark in every program that makes a PDF.
pdf_text : Str -> Str
pdf_text = |id| Str.join_with([page_mark, id], "\u(0)").drop_prefix("${page_mark}\u(0)")

# Why a kind did not do its work. A refusal of `Io.restrict` or of the grants is `NotGranted`;
# status 0 is the answer of a host that does not know the kind.
error : Io.Answer -> Print.Err
error = |r|
	match r.status {
		2 => Canceled
		3 if r.text.starts_with("denied:") or r.text.starts_with("not granted:") => NotGranted
		0 | 3 => NotHere(r.text)
		_ => Failed(r.text)
	}

page_result : Io.Answer -> Try([Printed, Dismissed], Print.Err)
page_result = |r|
	match r.status {
		200 => Ok(Printed)
		7 => Ok(Dismissed)
		_ => Err(error(r))
	}

pdf_result : Io.Answer -> Try(List(U8), Print.Err)
pdf_result = |r| if (r.status == 200) Ok(r.body) else Err(error(r))

# ------------------------------------------------------------ expects

expect pdf_text("invoice") == "invoice"
expect page_result({ status: 200, num: 0, text: "", body: [] }) == Ok(Printed)
expect page_result({ status: 7, num: 0, text: "", body: [] }) == Ok(Dismissed)
expect page_result({ status: 2, num: 0, text: "", body: [] }) == Err(Canceled)
expect page_result({ status: 3, num: 0, text: "not granted: Grant.print", body: [] }) == Err(NotGranted)
expect page_result({ status: 3, num: 0, text: "print: not on DVUI", body: [] }) == Err(NotHere("print: not on DVUI"))
expect pdf_result({ status: 200, num: 0, text: "", body: [1, 2] }) == Ok([1, 2])
expect pdf_result({ status: 4, num: 0, text: "no element with this id", body: [] }) == Err(Failed("no element with this id"))
