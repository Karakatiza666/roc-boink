import core.Io

## The desktop around the app (DESIGN.md "Batch 3C"): open a URL or a file in
## its default app, show a notification, read an environment variable.
Desktop :: [].{

	## Open `target` (a URL, or a file path) in its default app (`xdg-open`).
	## Waits until the opener has handed it over.
	open! : Io(s), Str => Try({}, [OpenFailed(Str), Canceled])
	open! = |io, target| launched(io.op!(45, 0, target, []))

	## Show a desktop notification (`notify-send`).
	notify! : Io(s), Str, Str => Try({}, [OpenFailed(Str), Canceled])
	notify! = |io, title, body| launched(io.op!(46, 0, "${title}\u(0)${body}", []))

	## An environment variable.
	env! : Io(s), Str => Try(Str, [NotSet])
	env! = |io, name| {
		r = io.op!(47, 0, name, [])
		if (r.status == 200) Ok(r.text) else Err(NotSet)
	}
}

launched : Io.Answer -> Try({}, [OpenFailed(Str), Canceled])
launched = |r|
	match r.status {
		200 if r.num.to_u32_wrap() == 0 => Ok({})
		200 => Err(OpenFailed("exit code ${r.num.to_u32_wrap().to_str()}"))
		2 => Err(Canceled)
		_ => Err(OpenFailed(r.text))
	}
