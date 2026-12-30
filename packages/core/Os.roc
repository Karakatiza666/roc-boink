import Io

## The system around the app, over the `Io` kinds 45 (open), 47 (environment
## variable) and 188 (announce). A host that has a kind does the call; a host that does not
## answers status 3 with its reason. Blitz and DVUI have open and environment
## variables (the platform module `Desktop` calls these functions); the macOS host
## does all three. Calls that wait run in a task and take its `io`; `announce!` never waits.
Os :: [].{

	## Open `target` (a URL, or a file path) in its default app: `xdg-open` on Linux, `open` on
	## macOS, `ShellExecuteW` on Windows. Waits until the opener has handed it over: `Ok` when
	## it ended with exit code 0, or still runs after 5 s (it became the program that shows
	## the target). What it started is on its own: a cancel or the app's end drops only the wait.
	## Any scheme: the choice is the app's (a click on an `<a href>` opens only http, https and
	## mailto). A target with a leading `-` is `OpenFailed` on every system, as `xdg-open` would
	## read it as an option: write `./-name` for such a file.
	open! : Io(s), Str => Try({}, [OpenFailed(Str), Canceled])
	open! = |io, target| open_result(io.op!(45, 0, target, []))

	## The value of an environment variable. `NotSet` when it is not set, or the host has no
	## environment (the web, iOS, Android).
	env! : Io(s), Str => Try(Str, [NotSet])
	env! = |io, name| {
		r = io.op!(47, 0, name, [])
		if (r.status == 200) Ok(r.text) else Err(NotSet)
	}

	## Say `text` with the screen reader: VoiceOver on macOS, a live region on the web.
	## `Polite` waits for the speech in progress, `Assertive` interrupts it. Hosts that
	## have no screen reader in this release do nothing. Never waits.
	announce! : Io(s), Str, [Polite, Assertive] => {}
	announce! = |io, text, politeness| {
		_ = io.op!(188, 0, announcement(politeness, text), [])
		{}
	}
}

# The answer of kind 45: 200 with exit code 0 is `Ok`; a non-zero code, a cancel and any
# other status are errors with the reason.
open_result : Io.Answer -> Try({}, [OpenFailed(Str), Canceled])
open_result = |r|
	match r.status {
		200 if r.num.to_u32_wrap() == 0 => Ok({})
		200 => Err(OpenFailed("exit code ${r.num.to_u32_wrap().to_str()}"))
		2 => Err(Canceled)
		_ => Err(OpenFailed(r.text))
	}

# The text of kind 188: the live mode, a NUL, then the message.
announcement : [Polite, Assertive], Str -> Str
announcement = |politeness, text| {
	mode = match politeness {
		Polite => "polite"
		Assertive => "assertive"
	}
	"${mode}\u(0)${text}"
}

expect announcement(Polite, "Saved") == "polite\u(0)Saved"
expect announcement(Assertive, "Failed") == "assertive\u(0)Failed"
expect open_result({ status: 200, num: 0, text: "", body: [] }) == Ok({})
expect open_result({ status: 200, num: 3, text: "", body: [] }) == Err(OpenFailed("exit code 3"))
expect open_result({ status: 2, num: 0, text: "", body: [] }) == Err(Canceled)
expect open_result({ status: 3, num: 0, text: "open: not on this host", body: [] }) == Err(OpenFailed("open: not on this host"))
