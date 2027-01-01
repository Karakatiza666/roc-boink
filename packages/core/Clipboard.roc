import Io
import Ctx
import Out

## The system clipboard, on every platform, over the host kinds 40 and 41
## (docs/gpu/DESIGN.md 5.3). A host with no clipboard answers `NotHere` with the reason.
## In a task use `text!` and `set_text!`; in a handler use `copy!` and `paste!`.
Clipboard :: [].{

	## Why the clipboard gave no text: `Empty` it holds none, `Denied` the user or the
	## browser refused, `NotHere` this host or page cannot (the reason), `Canceled` the
	## task was canceled.
	Problem : [Empty, Denied, NotHere(Str), Canceled]

	## The text on the clipboard. Web: the browser can ask the user first.
	text! : Io(s) => Try(Str, Clipboard.Problem)
	text! = |io| {
		a = io.op!(40, 0, "", [])
		read_result(a.status, a.text)
	}

	## Put `text` on the clipboard.
	set_text! : Io(s), Str => Try({}, [Denied, NotHere(Str), Canceled])
	set_text! = |io, text| {
		a = io.op!(41, 0, text, [])
		match a.status {
			200 => Ok({})
			2 => Err(Canceled)
			5 => Err(Denied)
			_ => Err(NotHere(a.text))
		}
	}

	## From a handler: put `text` on the clipboard. A failure goes to the console.
	## On the web the write starts inside the click or key press that runs the handler.
	copy! : Ctx(s), Str => {}
	copy! = |ctx, text| (ctx.send!)(Reply(Call(41, 0, text, []), |_| |s, _, _| s))

	## From a handler: read the clipboard, then run `reply`.
	paste! : Ctx(s), (Try(Str, Clipboard.Problem) -> (s -> s)) => {}
	paste! = |ctx, reply|
		(ctx.send!)(
			Reply(
				Call(40, 0, "", []),
				|p| {
					f = reply(read_result(p.status, p.value))
					|s, _, _| f(s)
				},
			),
		)
}

# The answer of kind 40.
read_result : U16, Str -> Try(Str, Clipboard.Problem)
read_result = |status, text|
	match status {
		200 => Ok(text)
		7 => Err(Empty)
		2 => Err(Canceled)
		5 => Err(Denied)
		_ => Err(NotHere(text))
	}
