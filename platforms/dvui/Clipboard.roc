import core.Io

## The system clipboard's text (DESIGN.md "Batch 3C"). In a window this is the
## desktop's clipboard; headless (`--boink-run`, tests) a clipboard of the app's
## own. Text widgets already handle their own copy and paste keys.
##
## `core.Clipboard` does the same on every platform and says why a call failed. Use it
## in new code.
Clipboard :: [].{

	## The clipboard's text; `Empty` when it holds none.
	text! : Io(s) => Try(Str, [Empty])
	text! = |io| {
		r = io.op!(40, 0, "", [])
		if (r.status == 200) Ok(r.text) else Err(Empty)
	}

	## Put `text` on the clipboard.
	set_text! : Io(s), Str => {}
	set_text! = |io, text| {
		_ = io.op!(41, 0, text, [])
		{}
	}
}
