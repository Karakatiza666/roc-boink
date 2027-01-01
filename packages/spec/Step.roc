import Scm

## The typed steps of a Boink spec (docs/BOINK_SPECS.md 3).
##
## ```scheme
## (test "name"
##   (setup ...)   ; optional: app, args, seed, initial-location, file, local-storage, session-storage
##   (steps ...))  ; at least one step
## ```
##
## `parse` reads a `.scm` file. A step outside `(only HOST... STEP...)` is a
## core step that every runner runs; a host step (`size`, `drag`, ...) must
## be in an `only` block. `for_host` gives the steps of one runner and
## refuses, with the step's name, a core step that runner cannot run.
##
## Each step's grammar is written once, against a cursor that reads either
## the arguments of a `.scm` form or the tokens of a canonical step line
## (`Emit`), so both spellings mean the same steps.
Step := [
	## A click: the pointer moves to the element, goes down and up, and the click follows
	## (docs/BOINK_SPECS.md 3.1, row EV4). `Ptr`: the pointer options.
	Click(Loc, Ptr),

	## Two clicks and a `dblclick` on the element (the browser's double click).
	DblClick(Loc),
	Fill(Loc, Str),
	Check(Loc),
	Uncheck(Loc),
	SelectOption(Loc, Str),

	## A key press. `code` is the physical key (`:code`; "" derives it from the key);
	## `composing` and `altgraph` mark a key of an IME composition and a held AltGraph
	## (row KE0; docs/BOINK_SPECS.md 3.1).
	Press({ target : [Focused, At(Loc)], chord : Chord, code : Str, composing : Bool, altgraph : Bool }),
	Focus(Loc),
	Blur(Loc),
	Submit(Loc),
	Navigate(Str),
	Back,
	Forward,
	PointerMove(Loc, Ptr),
	PointerDown(Loc, Ptr),

	## A `pointerup` at the middle of the element, without the rest of a click.
	PointerUp(Loc, Ptr),

	## A `pointercancel` of the pointer that is down (a lost capture, a system gesture).
	PointerCancel(Loc, Ptr),

	## A right click: `pointerdown`, `contextmenu`, `pointerup` and the `auxclick` of the
	## secondary button.
	ContextClick(Loc, Ptr),

	## A touch held for `ms` of virtual time (`:ms`, 500 by default): `pointerdown`, then the
	## `contextmenu` of a long press once 500 ms have passed, then `pointerup`; a shorter
	## hold is a tap (`click`).
	LongPress(Loc, U64),
	ExpectText(Loc, Str),
	ExpectValue(Loc, Str),
	ExpectVisible(Loc),
	ExpectAbsent(Loc),
	ExpectAttr({ target : Loc, name : Str, value : Str }),
	ExpectNoAttr({ target : Loc, name : Str }),
	ExpectChecked(Loc, Bool),
	ExpectDisabled(Loc, Bool),
	ExpectFocused(Loc),
	ExpectLocation(Str),
	ExpectTitle(Str),

	## RT11: the user closes the window (a browser tab: `beforeunload`); the outcome is
	## `expect-held`'s.
	CloseWindow,

	## RT11: the outcome of the last `close-window`: `close` (a leave guard held it; the
	## dialog's answer was Cancel) or `none` (the window would close).
	ExpectHeld(Str),
	ExpectCount(Loc, U64),
	StubHttp({ label : Str, url : Str, status : U64, body : Str, headers : List({ name : Str, value : Str }), after : U64, chunks : List(Str), every : U64 }),
	StubHttpReject({ label : Str, kind : [Network, Timeout], detail : Str }),
	RunEffect(U64),
	ExpectPendingEffects(U64),
	ExpectRequest({ url : Str, method : Str, headers : List({ name : Str, value : Str }), body : [Any, Is(Str)], count : U64 }),
	TickInterval(U64),
	EmitPort({ port : Str, json : Str }),
	AnswerPort({ occurrence : U64, answer : [Reply(Str), Throw(Str), TooLarge, Timeout] }),
	ExpectPortSent({ port : Str, index : U64, json : Str }),

	## JS effects (core `Js`, docs/BOINK_SPECS.md 6.27). `name` is "Module.export" (a
	## package's is "key/Module.export"). `answer-js` stages the answer of the next call or
	## stream start of the name, `emit-js` sends an event to each running stream of it.
	AnswerJs({ name : Str, answer : [Reply(Str), Fail(Str), Throw(Str), Hold, Handle] }),
	EmitJs({ name : Str, event : [Value(Str), End, Fail(Str)] }),
	ExpectJsCall({ name : Str, index : U64, json : Str }),
	ExpectJsListening({ name : Str, count : U64 }),

	## The `send` of a JS component (`name` with the value `json`), for a runner with no
	## browser: each `<Component>` on the page gets it.
	EmitComponent({ component : Str, name : Str, json : Str }),
	ExpectLaw,

	## A checkpoint of the reactivity counts (docs/BOINK_SPECS.md 17, RT1): the render law and
	## the debug check, then the counts of every kind (`react_kinds`) since the start of the
	## last action step (`is_action`), printed as `react` lines beside the verdict line. Each
	## kind is exact, those of `at_most` (deltas, or `all` of them) at most the recorded
	## value; those of `skip` are not counted. Both lists in the order of `react_kinds`.
	ExpectReact({ name : Str, at_most : List(Str), skip : List(Str) }),

	## The debug check of the check host told this one line (a broken promise) since the
	## last `expect-promise`, and no other; `expect-law` then reads only the newer lines.
	ExpectPromise(Str),

	## The render law failed, and its first failure is this text: `render R, live DOM D`,
	## where the static render and the live DOM first differ. `expect-law` then reads only
	## the debug check's lines.
	ExpectLawFail(Str),
	ExpectCalls(U64),
	ExpectWrites(U64),
	ExpectAllocs(Str),
	ExpectBlocks(U64),
	ExpectSubs(U64),
	ExpectTasks(List(Str)),

	## The task failures since the last task check (the web host's `taskFailures`,
	## "PATH: ERROR", and `taskErrors`): none, or exactly one, which is the text.
	ExpectNoTaskErrors,
	ExpectTaskError(Str),
	MarkNode(Loc, Str),
	ExpectSameNode(Loc, Str),
	Advance(U64),
	Wait(U64),
	DevSave,
	DevError(Str),
	Until({ ms : U64, check : Step }),
	Size({ width : U64, height : U64, scale : Dec }),
	Scheme([Light, Dark]),
	Motion([Reduce, NoPreference]),
	Ime([Enable, Disable, Preedit({ text : Str, cursor : [AtEnd, At(U64)] }), Commit(Str), ClearCommit(Str)]),
	Wheel(Loc, I64, Ptr),
	Drag({ target : Loc, from_x : Dec, from_y : Dec, to_x : Dec, to_y : Dec }),
	ExpectRect({ target : Loc, x : Dec, y : Dec, width : Dec, height : Dec }),
	Screenshot(Str),
	Mark(Str),
	Delta({ mark : Str, field : Str, min : I64, max : I64 }),
	BenchWheel({ target : Loc, dy : I64, frames : U64 }),
	Labels,
	Slide(Loc, Dec),
	Dump,
	Scroll({ target : Loc, first : U64, count : U64 }),
	ExpectRange({ target : Loc, start : U64, end : U64, len : U64 }),
	ExpectRows(Loc, U64),
	ExpectViews({ target : Loc, min : U64, max : U64 }),
	ExpectAppKit({ counter : Str, min : U64, max : U64 }),
	ExpectAnim(Loc, Str),
	ExpectLeaving(U64),
	Frame(U64),
	StepSource({ source : Str, count : U64 }),
	ExpectSurfaces({ shown : U64, ticking : U64, time : U64 }),
	ExpectScene(Loc, Str),

	## A menu choice (macOS, MS-M2): the menu item at the end of a path of titles, in the
	## menu bar (`menu`: menu titles, then the item), in the context menu at the element
	## (`context-menu`), or in the menu of a menu button (`menu-button`).
	Menu(List(Str)),
	ContextMenu(Loc, List(Str)),
	MenuButton(Loc, List(Str)),

	## A choice in the menu of a `<status-item>` (MS-SI1): the item's key, then the path of
	## titles; with the key alone, a click on an item that has no menu.
	StatusItem(List(Str)),

	## The state of a menu-bar item: `enabled`, `disabled`, `checked` or `unchecked`.
	ExpectMenuItem({ state : Str, path : List(Str) }),

	## The close guard and the quit (macOS, MS-L1): Mod+Q; a button of the host's sheet
	## "Discard unsaved changes?" (`Discard` or `Cancel`); the state of the quit: `none` (no
	## quit asked), `waiting` (it waits for the user), `canceled` or `done` (the app ended, also
	## by the close of the main window).
	Quit,
	AnswerQuestion(Str),
	ExpectQuit(Str),

	## MS-H1: a click on the Dock icon, and the app that stays with no window in sight.
	Reopen,
	ExpectRunning,
	WorkerPool(U64),
	AwaitWork,
	ExpectWorkers(List({ name : Str, count : U64 })),
	Files({ target : Loc, names : List(Str) }),
	Drop({ target : Loc, names : List(Str) }),
	Reload,
	ExpectStorage(Str, Str),
	ExpectNoStorage(Str),
	StorageChanged({ key : Str, value : Try(Str, [Removed]) }),
	ExpectSaved(Str, Str),
	ExpectCss({ target : Loc, prop : Str, value : Str }),
	ExpectAnimating(Bool),
	ExpectAnimations({ target : Loc, count : U64, subtree : Bool }),
	ExpectKeyframes(U64),
	ExpectFrames(U64),
	ExpectScroll({ x : Dec, y : Dec }),
	ExpectEntry(Loc, Str),

	## The app's handler for `event` on the element runs with `data`, with no input
	## simulated (the task scripts' `type` and `fire`; docs/BOINK_SPECS.md 6.10).
	Dispatch({ target : Loc, event : Str, data : Str }),

	## The test host's next request of the service `name` gets this answer: a status
	## (200: done) and a text. `hold`: it waits until its task is canceled. The name
	## `io KIND` answers any system kind (docs/BOINK_SPECS.md 6.13).
	HostAnswer({ name : Str, status : U64, text : Str, hold : Bool }),

	## The host sends the outside event `name` with `data`, such as `paste-text`.
	HostEvent({ name : Str, data : Str }),

	## The test host made the request `Line`, which this step takes off its log.
	## `Nothing`: no request is left in the log.
	ExpectHost([Line(Str), Nothing]),
	ExpectStatus({ url : Str, status : U64 }),
	ExpectHeader({ url : Str, name : Str, value : Str }),
	ExpectBodyHas({ url : Str, text : Str }),
	ExpectBodyLacks({ url : Str, text : Str }),
	ExpectHydrated,
	ExpectAdopted,
	Host({ words : List(Str), nth : [Unique, Nth(U64)] }),
].{
	is_eq : _

	## An element of the page. `nth` is today's `@n`: zero-based, and
	## `Unique` (no `:nth`) means the locator must match one element only.
	Loc : { by : By, nth : [Unique, Nth(U64)] }

	## `Role` matches an explicit or implicit ARIA role with its accessible
	## name; `Label` an `aria-label` or a `<label>`; `Text` an element whose
	## text is exactly the string; `TestId` its `data-testid`; `Css` a CSS
	## selector of the app's vocabulary.
	By : [Role({ role : Str, name : Str }), Label(Str), Text(Str), TestId(Str), Css(Str)]

	## A key with its modifiers, from `"Control+Shift+a"`. `primary` is `Primary+`, the
	## platform's shortcut key: Control on the native, web and Blitz runners off Apple, Command
	## on the macOS runner; `ctrl` and `meta` are the physical Control and Meta keys.
	Chord : { ctrl : Bool, alt : Bool, shift : Bool, meta : Bool, primary : Bool, key : Str }

	## The options of a pointer step (row EV4, `:button`, `:mods`, `:kind`, `:pressure`,
	## `:clicks`, `:id`, `:zoom`): `Auto` and 0 are the step's own default (the primary
	## button, no modifier, a mouse, the device's pressure, one click, the kind's own pointer
	## id). `mods` are the names of a chord in the order Primary, Control, Alt, Shift, Meta.
	Ptr : { button : [Auto, Primary, Middle, Secondary, Back, Forward], mods : List(Str), kind : [Mouse, Pen, Touch], pressure : [Auto, Set(Dec)], clicks : U64, id : U64, zoom : Bool }

	## The options of a step that gives none.
	ptr0 : Ptr
	ptr0 = { button: Auto, mods: [], kind: Mouse, pressure: Auto, clicks: 0, id: 0, zoom: Bool.False }

	## The runners (docs/BOINK_SPECS.md 1). `Dvui` is the DVUI spec driver on the
	## engine, `DvuiWalk` the same driver on the DVUI walk (DVUI's testing
	## backend: real widgets, synthetic input; docs/BOINK_SPECS.md 6.4).
	## `Android` is the Linux test host of the Android platform: the macOS
	## test host's spec mode with the Android engine root.
	Host : [Native, Web, Blitz, Dvui, DvuiWalk, Macos, Android]

	## The host names, for the messages that list them.
	host_list : Str
	host_list = "native, web, blitz, dvui, dvui-walk, macos or android"

	## The setup of a spec. `App` names the app and its view vocabulary.
	## `Page` is the path of the page the web runner opens on the run's base URL
	## (a page of an external server, docs/BOINK_SPECS.md 6.6), in place of
	## serve.mjs's `/NAME/` page of the app. `Hosts` names the only runners that
	## run the spec; the others skip it with one line (`runs_on`). `Bare` opens
	## the app's page without its stylesheets (serve.mjs's `bare`, docs/BOINK_SPECS.md
	## 6.11), as the Blitz window has none; the other runners have no stylesheet
	## and ignore it.
	## `Storage` seeds the spec-local store before the app starts (`local-storage`,
	## `session-storage`); `File` is a file the `files` and `drop` steps pick by name.
	Setup : [App({ path : Str, view : [Html, Dvui, Macos, Android] }), Args(Str), Seed(U64), InitialLocation(Str), File({ name : Str, mime : Str, text : Str }), Storage({ area : [Local, Session], key : Str, value : Str }), Page(Str), Hosts(List(Host)), Bare, Folder({ name : Str, files : List({ path : Str, text : Str }) })]

	## A step, the hosts of its `only` block (empty: a core step) and where
	## it was written.
	Placed : { step : Step, only : List(Host), pos : Scm.Pos }

	## A parsed spec.
	Spec : { name : Str, setup : List(Setup), steps : List(Placed) }

	## A spec without its positions, to compare two spellings of it.
	Shape : { name : Str, setup : List(Setup), steps : List({ step : Step, only : List(Host) }) }

	shape : Spec -> Shape
	shape = |spec| { name: spec.name, setup: spec.setup, steps: spec.steps.map(|p| { step: p.step, only: p.only }) }

	# ------------------------------------------------------------- the spec

	## Parse one `.scm` spec file.
	parse : Str -> Try(Spec, Scm.Problem)
	parse = |source| {
		root = Scm.read_one(source)?
		(items, pos) = match root {
			List(xs, p) => (xs, p)
			other => return Err(Scm.bad(other, "a spec is one (test \"name\" ...) form"))
		}
		head = items.get(0) ?? return Err({ pos, message: "a spec is one (test \"name\" ...) form" })
		if !Scm.is_sym(head, "test") {
			return Err(Scm.bad(head, "a spec starts with `test`"))
		}
		test_name = match items.get(1) {
			Ok(Str(s, _)) => s
			Ok(other) => return Err(Scm.bad(other, "the test name must be a string"))
			Err(_) => return Err({ pos, message: "the test needs a name" })
		}
		var $setup = []
		var $steps = []
		var $saw_setup = Bool.False
		var $saw_steps = Bool.False
		for section in items.drop_first(2) {
			(sub, spos) = match section {
				List(xs, p) => (xs, p)
				other => return Err(Scm.bad(other, "expected a (setup ...) or (steps ...) section"))
			}
			first = sub.get(0) ?? return Err({ pos: spos, message: "empty section" })
			if Scm.is_sym(first, "setup") {
				if $saw_setup or $saw_steps {
					return Err({ pos: spos, message: "setup must come once, before steps" })
				}
				$saw_setup = Bool.True
				for f in sub.drop_first(1) {
					$setup = $setup.append({ item: Step.setup_form(f)?, pos: Scm.pos_of(f) })
				}
			} else if Scm.is_sym(first, "steps") {
				if $saw_steps {
					return Err({ pos: spos, message: "steps must come once" })
				}
				$saw_steps = Bool.True
				if sub.len() == 1 {
					return Err({ pos: spos, message: "steps must hold at least one step" })
				}
				for f in sub.drop_first(1) {
					$steps = $steps.concat(Step.top_form(f)?)
				}
			} else {
				return Err(Scm.bad(first, "unknown section ${Scm.show(first)}; expected setup or steps"))
			}
		}
		if !$saw_steps {
			return Err({ pos, message: "the test has no (steps ...) section" })
		}
		Step.finish({ name: test_name, setup: $setup, steps: $steps })
	}

	## The checks both spellings share: each setup item once (files by name),
	## and every host step in an `only` block.
	finish : { name : Str, setup : List({ item : Setup, pos : Scm.Pos }), steps : List(Placed) } -> Try(Spec, Scm.Problem)
	finish = |parts| {
		var $seen = []
		var $files = []
		var $folders = []
		for s in parts.setup {
			match s.item {
				File(f) => {
					if $files.contains(f.name) {
						return Err({ pos: s.pos, message: "file \"${f.name}\" is given more than once" })
					}
					$files = $files.append(f.name)
				}
				Folder(f) => {
					n = "folder \"${f.name}\""
					if $seen.contains(n) {
						return Err({ pos: s.pos, message: "${n} is given more than once" })
					}
					$seen = $seen.append(n)
					$folders = $folders.append(f.name)
					var $paths = []
					for file in f.files {
						if $paths.contains(file.path) {
							return Err({ pos: s.pos, message: "${n} has \"${file.path}\" twice" })
						}
						$paths = $paths.append(file.path)
					}
				}
				Storage({ area, key, .. }) => {
					n = "${if (area == Local) "local-storage" else "session-storage"} \"${key}\""
					if $seen.contains(n) {
						return Err({ pos: s.pos, message: "${n} is given more than once" })
					}
					$seen = $seen.append(n)
				}
				other => {
					# One app per view vocabulary: the HTML runners run the html one,
					# DVUI the dvui one (docs/BOINK_SPECS.md 7).
					n = match other {
						App({ view: Dvui, .. }) => "app (dvui)"
						App({ view: Macos, .. }) => "app (macos)"
						App({ view: Android, .. }) => "app (android)"
						_ => Step.setup_name(other)
					}
					if $seen.contains(n) {
						return Err({ pos: s.pos, message: "${n} is given more than once" })
					}
					$seen = $seen.append(n)
				}
			}
		}
		# `bare` strips serve.mjs's own /NAME/ page; a served page is opened as its server sends it.
		if $seen.contains("bare") and $seen.contains("page") {
			at = parts.setup.find_first(|s| s.item == Bare) ?? { item: Bare, pos: { line: 1, column: 1 } }
			return Err({ pos: at.pos, message: "bare is for an app's page on serve.mjs; a served page (page ...) is opened as its server sends it" })
		}
		var $checkpoints = []
		for p in parts.steps {
			match p.step {
				ExpectReact({ name: n, .. }) => {
					if $checkpoints.contains(n) {
						return Err({ pos: p.pos, message: "expect-react \"${n}\" is given twice; a checkpoint name is unique in the spec" })
					}
					$checkpoints = $checkpoints.append(n)
				}
				_ => {}
			}
			if p.only.is_empty() and Step.is_host(p.step) {
				return Err({ pos: p.pos, message: "${Step.name(p.step)} is a host step; put it in (only HOST ...)" })
			}
			match p.step {
				# `files` also names a setup folder, on a folder `file-button` (macOS).
				Files({ names, .. }) =>
					for n in names {
						if !$files.contains(n) and !$folders.contains(n) {
							return Err({ pos: p.pos, message: "no file \"${n}\" in the setup; add (file \"${n}\" TYPE TEXT)" })
						}
					}
				Drop({ names, .. }) =>
					for n in names {
						if !$files.contains(n) {
							return Err({ pos: p.pos, message: "no file \"${n}\" in the setup; add (file \"${n}\" TYPE TEXT)" })
						}
					}
				_ => {}
			}
		}
		Ok({ name: parts.name, setup: parts.setup.map(|s| s.item), steps: parts.steps })
	}

	## A form of `(steps ...)`: one step, or an `only` block of steps.
	top_form : Scm.Sx -> Try(List(Placed), Scm.Problem)
	top_form = |sx|
		match sx {
			List([Sym("only", _), .. as rest], pos) => {
				var $hosts = []
				var $i = 0.U64
				while $i < rest.len() {
					match Scm.arg(rest, $i) {
						Sym(h, hpos) => {
							host = Step.host_of(h) ? |_| { pos: hpos, message: "unknown host ${h}; a host is ${Step.host_list}" }
							if $hosts.contains(host) {
								return Err({ pos: hpos, message: "host ${h} is named twice" })
							}
							$hosts = $hosts.append(host)
							$i = $i + 1
						}
						_ => break
					}
				}
				if $hosts.is_empty() {
					return Err({ pos, message: "only names at least one host: ${Step.host_list}" })
				}
				sub = rest.drop_first($i)
				if sub.is_empty() {
					return Err({ pos, message: "only holds at least one step" })
				}
				var $out = []
				for f in sub {
					match f {
						List([Sym("only", _), ..], p) => return Err({ pos: p, message: "only blocks do not nest" })
						List(_, _) => {
							$out = $out.append({ step: Step.form(f)?, only: $hosts, pos: Scm.pos_of(f) })
						}
						_ => return Err(Scm.bad(f, "only lists its hosts before its steps, got ${Scm.show(f)}"))
					}
				}
				Ok($out)
			}
			_ => Ok([{ step: Step.form(sx)?, only: [], pos: Scm.pos_of(sx) }])
		}

	host_of : Str -> Try(Host, [NotAHost])
	host_of = |h|
		match h {
			"native" => Ok(Native)
			"web" => Ok(Web)
			"blitz" => Ok(Blitz)
			"dvui" => Ok(Dvui)
			"macos" => Ok(Macos)
			"android" => Ok(Android)
			"dvui-walk" => Ok(DvuiWalk)
			_ => Err(NotAHost)
		}

	host_name : Host -> Str
	host_name = |h|
		match h {
			Native => "native"
			Web => "web"
			Blitz => "blitz"
			Dvui => "dvui"
			Macos => "macos"
			Android => "android"
			DvuiWalk => "dvui-walk"
		}

	## The steps one runner runs: the core steps and those of its `only`
	## blocks. A step the runner cannot run (`refusal`) refuses the spec with
	## the step's name (docs/BOINK_SPECS.md 3.2: no silent skip); for a core
	## step the message says to put it in an `only` block.
	for_host : Spec, Host -> Try(List(Placed), Scm.Problem)
	for_host = |spec, host| Step.for_runner(spec, host, |_| Bool.False)

	## `for_host` for a runner that also runs the refused steps `also`
	## accepts: the native runner with effects (`Native.run!`) runs the effect steps.
	for_runner : Spec, Host, (Step -> Bool) -> Try(List(Placed), Scm.Problem)
	for_runner = |spec, host, also| {
		var $out = []
		for p in spec.steps {
			core = p.only.is_empty()
			if core or p.only.contains(host) {
				if !also(p.step) {
					match Step.refusal(p.step, host) {
						Ok(why) => {
							hint = if (core) "; put it in (only ...) for the other hosts" else ""
							return Err({ pos: p.pos, message: "${Step.name(p.step)} does not run on ${Step.host_name(host)}: ${why}${hint}" })
						}
						Err(_) => {}
					}
				}
				$out = $out.append(p)
			}
		}
		Ok($out)
	}

	## Whether a runner runs a spec: a spec with `(hosts HOST...)` in its setup
	## runs on those runners only. The others skip it with one line
	## (`Emit.skip`), which is not a failure; no other step is read.
	runs_on : Spec, Host -> Bool
	runs_on = |spec, host|
		spec.setup.all(
			|s|
				match s {
					Hosts(hs) => hs.contains(host)
					_ => Bool.True
				},
		)

	## The view vocabulary of a runner's app: DVUI (on the engine and on the
	## walk) runs `window`, `row`, `button`...; macOS and Android their own
	## vocabularies; the other runners run HTML.
	view_of : Host -> [Html, Dvui, Macos, Android]
	view_of = |host|
		match host {
			Dvui | DvuiWalk => Dvui
			Macos => Macos
			Android => Android
			_ => Html
		}

	## The app a runner runs: the spec's `(app PATH)` of the runner's view
	## vocabulary (`view_of`).
	app_for : Spec, Host -> Try(Str, Str)
	app_for = |spec, host| {
		want = Step.view_of(host)
		found = spec.setup.fold(
			Err(NoApp),
			|acc, s| match s {
				App({ path, view }) if view == want => Ok(path)
				_ => acc
			},
		)
		match found {
			Ok(path) => Ok(path)
			Err(NoApp) =>
				Err(
					if want == Dvui {
						"the ${Step.host_name(host)} runner needs an app of the dvui vocabulary: (setup (app \"PATH.roc\" dvui))"
					} else if want == Macos {
						"the macos runner needs an app of the macos vocabulary: (setup (app \"PATH.roc\" macos))"
					} else if want == Android {
						"the android runner needs an app of the android vocabulary: (setup (app \"PATH.roc\" android))"
					} else {
						"the ${Step.host_name(host)} runner needs an html app: (setup (app \"PATH.roc\"))"
					},
				)
		}
	}

	## Why the web runner cannot run a step of a spec that opens a served page
	## (`(page PATH)`, docs/BOINK_SPECS.md 6.6): the page is the server's, so it
	## has no test clock (serve.mjs adds test-clock.js only to its own `/NAME/`
	## pages with `manual-time`), and the steps that need the clock are refused.
	page_refusal : Spec, Host -> Try({}, Scm.Problem)
	page_refusal = |spec, host| {
		has_page = spec.setup.any(
			|s|
				match s {
					Page(_) => Bool.True
					_ => Bool.False
				},
		)
		if host != Web or !has_page {
			return Ok({})
		}
		for p in spec.steps {
			if (p.only.is_empty() or p.only.contains(Web)) and Step.clocked(p.step) {
				return Err({ pos: p.pos, message: "${Step.name(p.step)} does not run on web: it needs the test clock, which a served page (page ...) has not (serve.mjs gives it only to its /NAME/ pages)" })
			}
			if (p.only.is_empty() or p.only.contains(Web)) and Step.stubbed(p.step) {
				return Err({ pos: p.pos, message: "${Step.name(p.step)} does not run on web: it needs the HTTP stubs, which a served page (page ...) has not (serve.mjs gives them only to its /NAME/ pages)" })
			}
		}
		Ok({})
	}

	## Why the web runner cannot run a spec's port steps: the port hooks
	## (platforms/web/www/test-ports.js) and the `resub` hook (test-resub.js) both
	## wrap the wasm exports at `WebAssembly.instantiate`, and the second hook does not
	## take the first one's copy, so a spec with both would run one of them unhooked
	## (`emit-port` would count no fire, or `resub` would find no hook). The web runner
	## refuses the first port step of such a spec (docs/BOINK_SPECS.md 6.15).
	port_refusal : Spec, Host -> Try({}, Scm.Problem)
	port_refusal = |spec, host| {
		runs = |p| p.only.is_empty() or p.only.contains(host)
		resub = spec.steps.any(|p| runs(p) and p.step == Host({ words: ["resub"], nth: Unique }))
		if host != Web or !resub {
			return Ok({})
		}
		for p in spec.steps {
			if runs(p) and Step.ported(p.step) {
				return Err({ pos: p.pos, message: "${Step.name(p.step)} does not run on web with (host resub): the port hooks and the resub hook both wrap the wasm exports (test-ports.js, test-resub.js); put them in two specs" })
			}
		}
		Ok({})
	}

	## The steps of the web runner's port hooks (platforms/web/www/test-ports.js).
	ported : Step -> Bool
	ported = |step|
		match step {
			EmitPort(_) | AnswerPort(_) | ExpectPortSent(_) => Bool.True
			_ => Bool.False
		}

	## The steps of JS effects and components: they run on the native and web runners.
	js_step : Step -> Bool
	js_step = |step|
		match step {
			AnswerJs(_) | EmitJs(_) | ExpectJsCall(_) | ExpectJsListening(_) | EmitComponent(_) => Bool.True
			Until({ check, .. }) => Step.js_step(check)
			_ => Bool.False
		}

	## The `answer-js` steps before every other step: a runner stages them before the app
	## starts, so that the calls of `init!` can take them.
	leading_js_answers : List(Step.Placed) -> List({ name : Str, answer : [Reply(Str), Fail(Str), Throw(Str), Hold, Handle] })
	leading_js_answers = |placed| {
		var $out = []
		for p in placed {
			match p.step {
				AnswerJs(a) => {
					$out = $out.append(a)
				}
				_ => return $out
			}
		}
		$out
	}

	## Whether two JSON texts are one value: the order of the keys and the space do not count.
	## A number or a string is as written. A text that is no JSON is equal to itself only.
	same_json : Str, Str -> Bool
	same_json = |a, b| Step.canonical_json(a) == Step.canonical_json(b)

	## A JSON text with no space and with the keys of each object in order.
	canonical_json : Str -> Str
	canonical_json = |json| {
		bytes = json.to_utf8()
		match json_value(bytes, json_space(bytes, 0)) {
			Ok((out, end)) if json_space(bytes, end) == bytes.len() => out
			_ => json
		}
	}

	## The steps of the web runner's HTTP stubs (platforms/web/www/test-http.js).
	stubbed : Step -> Bool
	stubbed = |step|
		match step {
			StubHttp(_) | StubHttpReject(_) | RunEffect(_) | ExpectPendingEffects(_) | ExpectRequest(_) => Bool.True
			_ => Bool.False
		}

	## The steps the web runner runs on its test clock (`testClock`): virtual
	## time, intervals and the frame and animation counts.
	clocked : Step -> Bool
	clocked = |step|
		match step {
			Advance(_) | TickInterval(_) | ExpectAnimating(_) | ExpectFrames(_) => Bool.True
			Until({ check, .. }) => Step.clocked(check)
			_ => Bool.False
		}

	## Why a step cannot run on a host (docs/BOINK_SPECS.md 5 and 6.1): the one
	## list of every runner's refusals, so every runner refuses with the same
	## `error` line.
	refusal : Step, Host -> Try(Str, [Runs])
	refusal = |step, host|
		match (host, step) {
			(Blitz, s) | (Dvui, s) | (DvuiWalk, s) | (Macos, s) | (Android, s) if Step.js_step(s) => Ok("no JS on ${Step.host_name(host)}")
			(Web, EmitComponent(_)) => Ok("the component's JS runs on the web: act on the component")
			(Native, s) | (Web, s) | (Blitz, s) | (Dvui, s) | (DvuiWalk, s) if Step.test_host_step(s) => Ok("the recording test hosts of the macOS and Android runners read it")
			# SP5, F10: the web runner answers a request from its stub in the page (test-http.js); a stub of
			# chunks answers a transfer's reads (Io kinds 105 to 109, stream.js) chunk by chunk.
			(Web, ExpectAllocs(_)) => Ok("allocation limits come with SP5")
			(Web, ExpectTasks(_)) => Ok("the web host keeps no names of task nodes; (host expect running N) counts its running tasks")
			(Web, DevSave) | (Web, DevError(_)) => Ok("dev mode is not on the check host")
			# `drag` is a host step the web runner runs too (real mouse moves, docs/BOINK_SPECS.md 6.17).
			(Web, Drag(_)) => Err(Runs)
			# `ime` too (JF1): a composition through Chromium's DevTools protocol (tests/spec/cdp.mjs).
			(Web, Ime(_)) => Err(Runs)
			(Web, Host({ words, .. })) if Step.web_host(words) => Err(Runs)
			(Web, Until({ check: Host({ words, .. }), .. })) if Step.web_host(words) => Err(Runs)
			# The event has no data of its own on the web: the runtime reads it from the element.
			(Web, Dispatch({ data, .. })) => if (data == "") Err(Runs) else Ok("the web runtime reads an event's data from its element, so the web runner takes the data \"\" only")
			(Web, s) if Step.is_host(s) => Ok("a host step of another runner")
			# The pointer options and steps (EV4): the native, web (EV2), Blitz (EV3) and DVUI walk
			# (EV8) runners read them all. The macOS runner (EV7) runs them all but a finger: a Mac
			# has no touch screen. The DVUI engine driver has no pointer.
			(Macos, LongPress(_, _)) => Ok("a Mac has no touch screen: the macOS runner has no finger to hold; the native runner runs it")
			(Macos, s) if Step.touch_option(s) => Ok("a Mac has no touch screen: the macOS runner sends a mouse and a pen (:kind mouse|pen); the native runner runs :kind touch")
			(Dvui, s) if Step.pointer_options(s) => Ok("the DVUI engine driver sends no pointer options (:button, :mods, :kind, :pressure, :clicks, :id, :zoom); the DVUI walk runs them")
			(Native, s) | (Blitz, s) | (Dvui, s) | (DvuiWalk, s) if Step.served(s) => Ok("a check of a served page (an HTTP response, hydration); the web runner reads it")
			(Native, ExpectAllocs(_)) => Ok("the native runner has no allocator")
			(Native, ExpectPendingEffects(_)) => Ok(no_effects)
			(Native, ExpectRequest(_)) => Ok(no_effects)
			(Native, Wait(_)) => Ok("the native runner has virtual time only")
			(Native, Until(_)) => Ok("the native runner has virtual time only")
			(Native, RunEffect(_)) => Ok(no_effects)
			(Native, AnswerPort(_)) => Ok(no_effects)
			(Native, AnswerJs(_)) | (Native, EmitJs(_)) | (Native, ExpectJsCall(_)) | (Native, ExpectJsListening(_)) => Ok(no_effects)
			(Native, ExpectPortSent(_)) => Ok(no_effects)
			(Native, ExpectNoTaskErrors) | (Native, ExpectTaskError(_)) => Ok("the native runner keeps no task failures")
			(Native, ExpectBlocks(_)) => Ok("TestHost has no blocks")
			(Native, ExpectPromise(_)) | (Native, ExpectLawFail(_)) => Ok("TestHost has no debug check: its broken promises and the render law's first failure are the check host's (web)")
			(Native, DevSave) => Ok("TestHost has no dev mode")
			(Native, DevError(_)) => Ok("TestHost has no dev mode")
			(Native, s) if Step.rendered(s) => Ok("TestHost has no layout, style or animation clock (the web and Blitz runners have)")
			(Native, ExpectEntry(_, _)) => Ok("the native runner does not read it yet")
			(Native, s) if Step.is_host(s) => Ok("a host step of another runner")
			(Blitz, EmitPort(_)) | (Blitz, AnswerPort(_)) | (Blitz, ExpectPortSent(_)) => Ok("the Blitz platform has no ports")
			(Dvui, EmitPort(_)) | (Dvui, AnswerPort(_)) | (Dvui, ExpectPortSent(_)) => Ok("the DVUI platform has no ports")
			(DvuiWalk, EmitPort(_)) | (DvuiWalk, AnswerPort(_)) | (DvuiWalk, ExpectPortSent(_)) => Ok("the DVUI platform has no ports")
			(Dvui, s) | (DvuiWalk, s) if Step.css_check(s) => Ok("DVUI has no CSS animations or computed style; the walk's animation checks are host lines (expect tween, expect transitions)")
			(Blitz, s) if !Step.blitz_runs(s) => Ok(Step.not_yet(s, "Blitz"))
			(Dvui, s) if !Step.dvui_runs(s) => Ok(Step.not_yet(s, "DVUI"))
			(Macos, Press({ code, composing, altgraph, .. })) if code != "" or composing or altgraph => Ok("the macOS runner presses a chord at the shortcuts (a declared <shortcut>); :code, :composing and :altgraph are options of the key events of the web, Blitz and spec runners")
			(Dvui, Press({ chord: k, code, composing, altgraph, .. })) | (DvuiWalk, Press({ chord: k, code, composing, altgraph, .. })) if k.primary or code != "" or composing or altgraph => Ok("the DVUI drivers read a key name only, with no Primary+ and no key option")
			(Macos, Ime(Enable)) | (Macos, Ime(Disable)) => Ok("a Mac text field always takes the input method: the macOS runner has no ime enable or disable")
			(Macos, ExpectReact(_)) => Ok("the macOS runner reads no reactivity counters yet (RT1b: native, web, blitz, dvui and dvui-walk)")
			(Macos, s) if !Step.macos_runs(s) => Ok("the macOS runner does not read it")
			# The Android runner is the Linux test host of the macOS runner with the Android
			# engine root (platforms/android/engine/linux_host.zig), so it reads the same steps,
			# but the AppKit counts. Its pointer is a mouse or a pen, as on the Linux test host.
			(Android, LongPress(_, _)) => Ok("the Android test host sends a mouse and a pen only, so it has no finger to hold; the native runner runs it")
			(Android, s) if Step.touch_option(s) => Ok("the Android test host sends a mouse and a pen only (:kind mouse|pen); the native runner runs :kind touch")
			(Android, Press({ code, composing, altgraph, .. })) if code != "" or composing or altgraph => Ok("the Android test host presses a chord at the shortcuts (a declared <shortcut>); :code, :composing and :altgraph are options of the key events of the web, Blitz and spec runners")
			(Android, ExpectReact(_)) => Ok("the Android test host reads no reactivity counters yet (RT1b: native, web, blitz, dvui and dvui-walk)")
			(Android, ExpectAppKit(_)) => Ok("a count of AppKit views: the macOS runner reads it")
			(Android, ExpectRect(_)) => Ok("the place of an AppKit view: the macOS runner reads it")
			(Android, s) if !Step.macos_runs(s) => Ok("the Android test host does not read it")
			(DvuiWalk, s) if !Step.dvui_walk_runs(s) => Ok(Step.not_yet(s, "DVUI walk"))
			_ => Err(Runs)
		}

	## A step of the recording test host, which only the macOS runner has.
	test_host_step : Step -> Bool
	test_host_step = |step|
		match step {
			HostAnswer(_) | HostEvent(_) | ExpectHost(_) => Bool.True
			Until({ check, .. }) => Step.test_host_step(check)
			_ => Bool.False
		}

	## A pointer step with `:kind touch` (`refusal` for the macOS runner).
	touch_option : Step -> Bool
	touch_option = |step|
		match step {
			Click(_, o) | PointerMove(_, o) | PointerDown(_, o) | PointerUp(_, o) | PointerCancel(_, o) | ContextClick(_, o) | Wheel(_, _, o) => o.kind == Touch
			_ => Bool.False
		}

	## A pointer step with options: the runners but the native and macOS ones refuse it (`refusal`).
	pointer_options : Step -> Bool
	pointer_options = |step|
		match step {
			Click(_, o) | PointerMove(_, o) | PointerDown(_, o) | PointerUp(_, o) | Wheel(_, _, o) => o != Step.ptr0
			_ => Bool.False
		}

	## The steps the Blitz driver reads (the Blitz harness, `--boink-spec`;
	## docs/BOINK_SPECS.md 6.2). A step not listed is refused (`refusal`), so a
	## new step is refused until the driver reads it.
	blitz_runs : Step -> Bool
	blitz_runs = |step|
		match step {
			Click(_, _) | Fill(_, _) | Check(_) | Uncheck(_) | SelectOption(_, _) | Press(_) | Focus(_) | Blur(_) | PointerMove(_, _) => Bool.True
			# EV3: the pointer steps and their options.
			PointerDown(_, _) | PointerUp(_, _) | PointerCancel(_, _) | ContextClick(_, _) | LongPress(_, _) => Bool.True
			ExpectText(_, _) | ExpectValue(_, _) | ExpectVisible(_) | ExpectAbsent(_) | ExpectAttr(_) | ExpectNoAttr(_) => Bool.True
			ExpectChecked(_, _) | ExpectDisabled(_, _) | ExpectFocused(_) | ExpectCount(_, _) => Bool.True
			ExpectLaw | ExpectReact(_) | ExpectCalls(_) | ExpectWrites(_) | ExpectBlocks(_) | ExpectSubs(_) | Wait(_) => Bool.True
			Size(_) | Scheme(_) | Motion(_) | Ime(_) | Screenshot(_) | Mark(_) | Delta(_) | Labels => Bool.True
			Advance(_) | ExpectTasks(_) | ExpectTitle(_) | Host(_) | Dispatch(_) => Bool.True
			Navigate(_) | Back | Forward | ExpectLocation(_) => Bool.True
			CloseWindow | ExpectHeld(_) => Bool.True
			Wheel(_, _, _) | Drag(_) | ExpectRect(_) | BenchWheel(_) => Bool.True
			# A lazy each (WN4): the box scrolls so that place FIRST is at its top; the rows in view.
			Scroll(_) | ExpectRange(_) => Bool.True
			ExpectCss(_) | ExpectAnimating(_) | ExpectAnimations(_) | ExpectKeyframes(_) | ExpectFrames(_) | ExpectScroll(_) | ExpectEntry(_, _) => Bool.True
			Files(_) | Drop(_) | Reload | ExpectStorage(_, _) | ExpectNoStorage(_) | ExpectSaved(_, _) | StorageChanged(_) => Bool.True
			# `core.Worker` (GPU8): the job pool's size, and the job answers delivered.
			WorkerPool(_) | AwaitWork => Bool.True
			Until({ check, .. }) => Step.blitz_runs(check)
			_ => Bool.False
		}

	## The steps the DVUI driver reads (the engine-only script driver,
	## `--boink-spec`; docs/BOINK_SPECS.md 6.2). The store and picked files
	## since ST1b: `files` and `drop` give the node's `on_picked` the setup's files.
	## The focus steps since FS1: the driver's own focus, with `on_focus` records.
	dvui_runs : Step -> Bool
	dvui_runs = |step|
		match step {
			Click(_, _) | Fill(_, _) | Check(_) | Uncheck(_) | SelectOption(_, _) | Submit(_) => Bool.True
			Focus(_) | Blur(_) | ExpectFocused(_) => Bool.True
			ExpectText(_, _) | ExpectAttr(_) | ExpectNoAttr(_) | ExpectChecked(_, _) | ExpectDisabled(_, _) | ExpectCount(_, _) => Bool.True
			ExpectLaw | ExpectReact(_) | ExpectCalls(_) | ExpectWrites(_) | ExpectBlocks(_) | MarkNode(_, _) | ExpectSameNode(_, _) => Bool.True
			Press(_) | Advance(_) | Wait(_) | ExpectTasks(_) | Host(_) | Dispatch(_) | ExpectSubs(_) | ExpectTitle(_) => Bool.True
			WorkerPool(_) | AwaitWork => Bool.True
			Scheme(_) | Motion(_) => Bool.True
			Files(_) | Drop(_) | Reload | ExpectStorage(_, _) | ExpectNoStorage(_) | ExpectSaved(_, _) | StorageChanged(_) => Bool.True
			# The router's history (DV3): the host keeps its stack (`platforms/dvui/host/nav.zig`).
			Navigate(_) | Back | Forward | ExpectLocation(_) => Bool.True
			# The leave guard's close question (`<boink:leave>`).
			CloseWindow | ExpectHeld(_) => Bool.True
			Until({ check, .. }) => Step.dvui_runs(check)
			_ => Bool.False
		}

	## The steps the macOS runner reads (`platforms/macos/engine/linux_host.zig` and
	## `platforms/macos/host/test/Steps.swift`, spec mode; docs/BOINK_SPECS.md 6.13).
	## `Press` (at the focus: the shortcut matcher of C4, `Meta` is Command, `Alt` is
	## Option) and `PointerMove` (the hover chain) are read since step M7. `StubHttp`,
	## `StubHttpReject`, `RunEffect` and `ExpectPendingEffects` (simulated HTTP, the rules of
	## `Native.roc`: `tasks.zig` of the engine adapter) since step M12. `Focus`, `Blur` and
	## `ExpectFocused` (the window's first responder, a windowed row's `focusin` and `focusout`)
	## since M6 and M7's focus specs. `Wait` and `Until` wait for real time, which the
	## runner has not.
	macos_runs : Step -> Bool
	macos_runs = |step|
		match step {
			Click(_, _) | Fill(_, _) | Check(_) | Uncheck(_) | SelectOption(_, _) | Submit(_) | Advance(_) | Press(_) | PointerMove(_, _) => Bool.True
			PointerDown(_, _) | PointerUp(_, _) | PointerCancel(_, _) | ContextClick(_, _) | Wheel(_, _, _) => Bool.True
			# A double click on a list row activates it (MC-S19).
			DblClick(_) => Bool.True
			Focus(_) | Blur(_) | ExpectFocused(_) => Bool.True
			ExpectText(_, _) | ExpectValue(_, _) | ExpectVisible(_) | ExpectAbsent(_) | ExpectAttr(_) | ExpectNoAttr(_) => Bool.True
			ExpectChecked(_, _) | ExpectDisabled(_, _) | ExpectCount(_, _) => Bool.True
			ExpectLaw | ExpectCalls(_) | ExpectWrites(_) | ExpectBlocks(_) | ExpectSubs(_) | ExpectTitle(_) | Slide(_, _) | Dump => Bool.True
			Scroll(_) | ExpectRange(_) | ExpectRows(_, _) | ExpectViews(_) | ExpectAppKit(_) => Bool.True
			Scheme(_) | Motion(_) | ExpectAnim(_, _) | ExpectLeaving(_) | Screenshot(_) => Bool.True
			# An input method at the focused field (MC-S9): preedit, commit and clear-commit.
			Ime(_) => Bool.True
			StubHttp(_) | StubHttpReject(_) | RunEffect(_) | ExpectPendingEffects(_) => Bool.True
			Frame(_) | StepSource(_) | ExpectSurfaces(_) | ExpectScene(_, _) => Bool.True
			# The place of an element (MC-S15): the Mac runner alone, the Linux test host has no layout.
			ExpectRect(_) => Bool.True
			Menu(_) | ContextMenu(_, _) | MenuButton(_, _) | ExpectMenuItem(_) | StatusItem(_) => Bool.True
			# The close guard and the quit (MS-L1): the close of the main window and its outcome.
			CloseWindow | ExpectHeld(_) | Quit | AnswerQuestion(_) | ExpectQuit(_) | Reopen | ExpectRunning => Bool.True
			WorkerPool(_) | AwaitWork | ExpectWorkers(_) => Bool.True
			Files(_) | Drop(_) | Reload | ExpectStorage(_, _) | ExpectNoStorage(_) | ExpectSaved(_, _) => Bool.True
			# The router's history (RT6): the host keeps its stack (`engine/nav.zig`).
			Navigate(_) | Back | Forward | ExpectLocation(_) => Bool.True
			Host({ words, .. }) => Step.macos_host(words)
			HostAnswer(_) | HostEvent(_) | ExpectHost(_) => Bool.True
			_ => Bool.False
		}

	## The host lines the macOS runner reads (LD3M): `sim` (no record mode: nothing to do),
	## `expect running N` (the running tasks), the task layer's lines of DVUI,
	## `expect fork-copies N` and `expect job-copies N` (the lists the job glue copied),
	## `expect job-heaps N` and `expect job-heap-bytes N` (the heaps of jobs and services),
	## `select "#ID" A B` and `expect selection "#ID" A B` (a field's selection, in scalars),
	## `select-rows "#ID" PLACE...` (the rows of a list the user selects) and
	## `drag-row "#ID" PLACE GAP` (a row the user drags before another).
	macos_host : List(Str) -> Bool
	macos_host = |words|
		match words {
			["sim"] => Bool.True
			["expect", "running", n] => U64.from_str(n).is_ok()
			["expect", "fork-copies", n] => U64.from_str(n).is_ok()
			["expect", "job-copies", n] => U64.from_str(n).is_ok()
			["expect", "job-heaps", n] | ["expect", "job-heap-bytes", n] => U64.from_str(n).is_ok()
			# MC-S11: the user's selection in a field, and a check of it.
			["select", _, a, b] => U64.from_str(a).is_ok() and U64.from_str(b).is_ok()
			["expect", "selection", _, a, b] => U64.from_str(a).is_ok() and U64.from_str(b).is_ok()
			# MC-S19: the user selects rows of a list by place, mounted or not.
			["select-rows", _, .. as places] => places.all(|p| U64.from_str(p).is_ok())
			# MC-S20: the user drags a row of a list before another.
			["drag-row", _, place, gap] => U64.from_str(place).is_ok() and U64.from_str(gap).is_ok()
			_ => Bool.False
		}

	## The steps the DVUI walk reads (the same driver on DVUI's testing backend,
	## docs/BOINK_SPECS.md 6.4): the engine driver's, through DVUI's widgets,
	## and the steps that need DVUI's focus, pointer, boxes and theme. Its
	## host lines are the walk's verbs too (`slide`, `expect rects`, `resize`, ...).
	dvui_walk_runs : Step -> Bool
	dvui_walk_runs = |step|
		match step {
			PointerMove(_, _) | ExpectVisible(_) => Bool.True
			# EV8: the pointer steps and their options through DVUI's testing backend.
			PointerDown(_, _) | PointerUp(_, _) | PointerCancel(_, _) | ContextClick(_, _) | LongPress(_, _) | Wheel(_, _, _) => Bool.True
			Until({ check, .. }) => Step.dvui_walk_runs(check)
			_ => Step.dvui_runs(step)
		}

	## The checks of CSS animations, computed style and the frame clock (the
	## typed parity checks, docs/BOINK_SPECS.md 6.5): the web and Blitz
	## runners run them; DVUI has no CSS.
	css_check : Step -> Bool
	css_check = |step|
		match step {
			ExpectCss(_) | ExpectAnimating(_) | ExpectAnimations(_) | ExpectKeyframes(_) | ExpectFrames(_) | ExpectScroll(_) => Bool.True
			Until({ check, .. }) => Step.css_check(check)
			_ => Bool.False
		}

	## The checks of a page as a server sent it (docs/BOINK_SPECS.md 6.6): the
	## raw HTTP response of a URL and the hydration of the server's nodes. Only
	## the web runner reads them.
	served : Step -> Bool
	served = |step|
		match step {
			ExpectStatus(_) | ExpectHeader(_) | ExpectBodyHas(_) | ExpectBodyLacks(_) | ExpectHydrated | ExpectAdopted => Bool.True
			Until({ check, .. }) => Step.served(check)
			_ => Bool.False
		}

	## The core steps that need a rendered page: a viewport, media preferences,
	## layout, computed style or an animation clock. TestHost has none of them.
	rendered : Step -> Bool
	rendered = |step|
		match step {
			Size(_) | Scheme(_) | Motion(_) | ExpectRect(_) => Bool.True
			_ => Step.css_check(step)
		}

	## The reason the Blitz or DVUI driver gives for a step it does not read.
	not_yet : Step, Str -> Str
	not_yet = |step, host|
		match step {
			StubHttp(_) | StubHttpReject(_) | RunEffect(_) | ExpectPendingEffects(_) | ExpectRequest(_) | TickInterval(_) =>
				"the ${host} task layer answers requests by its routes and runs timers on its clock: (setup (seed N)), (host route ...) and advance; a request held for run-effect is not built yet"
			_ => "the ${host} driver does not read it yet"
		}

	# ------------------------------------------------------------- the steps

	## The step's name, as written in a spec and in a step line.
	name : Step -> Str
	name = |step|
		match step {
			Click(_, _) => "click"
			DblClick(_) => "dblclick"
			Fill(_, _) => "fill"
			Check(_) => "check"
			Uncheck(_) => "uncheck"
			SelectOption(_, _) => "select-option"
			Press(_) => "press"
			Focus(_) => "focus"
			Blur(_) => "blur"
			Submit(_) => "submit"
			Navigate(_) => "navigate"
			Back => "back"
			Forward => "forward"
			PointerMove(_, _) => "pointer-move"
			PointerDown(_, _) => "pointer-down"
			PointerUp(_, _) => "pointer-up"
			PointerCancel(_, _) => "pointer-cancel"
			ContextClick(_, _) => "context-click"
			LongPress(_, _) => "long-press"
			ExpectText(_, _) => "expect-text"
			ExpectValue(_, _) => "expect-value"
			ExpectVisible(_) => "expect-visible"
			ExpectAbsent(_) => "expect-absent"
			ExpectAttr(_) => "expect-attr"
			ExpectNoAttr(_) => "expect-no-attr"
			ExpectChecked(_, _) => "expect-checked"
			ExpectDisabled(_, _) => "expect-disabled"
			ExpectFocused(_) => "expect-focused"
			ExpectLocation(_) => "expect-current-location"
			ExpectTitle(_) => "expect-document-title"
			CloseWindow => "close-window"
			ExpectHeld(_) => "expect-held"
			ExpectCount(_, _) => "expect-count"
			StubHttp(_) => "stub-http"
			StubHttpReject(_) => "stub-http-reject"
			RunEffect(_) => "run-effect"
			ExpectPendingEffects(_) => "expect-pending-effects"
			ExpectRequest(_) => "expect-request"
			TickInterval(_) => "tick-interval"
			EmitPort(_) => "emit-port"
			AnswerPort(_) => "answer-port"
			AnswerJs(_) => "answer-js"
			EmitJs(_) => "emit-js"
			ExpectJsCall(_) => "expect-js-call"
			ExpectJsListening(_) => "expect-js-listening"
			EmitComponent(_) => "emit-component"
			ExpectPortSent(_) => "expect-port-sent"
			ExpectLaw => "expect-law"
			ExpectReact(_) => "expect-react"
			ExpectPromise(_) => "expect-promise"
			ExpectLawFail(_) => "expect-law-fail"
			ExpectCalls(_) => "expect-calls"
			ExpectWrites(_) => "expect-writes"
			ExpectAllocs(_) => "expect-allocs"
			ExpectBlocks(_) => "expect-blocks"
			ExpectSubs(_) => "expect-subs"
			ExpectTasks(_) => "expect-tasks"
			ExpectNoTaskErrors => "expect-no-task-errors"
			ExpectTaskError(_) => "expect-task-error"
			MarkNode(_, _) => "mark-node"
			ExpectSameNode(_, _) => "expect-same-node"
			Advance(_) => "advance"
			Wait(_) => "wait"
			DevSave => "dev-save"
			DevError(_) => "dev-error"
			Until(_) => "until"
			Size(_) => "size"
			Scheme(_) => "scheme"
			Motion(_) => "motion"
			Ime(_) => "ime"
			Wheel(_, _, _) => "wheel"
			Drag(_) => "drag"
			ExpectRect(_) => "expect-rect"
			Screenshot(_) => "screenshot"
			Mark(_) => "mark"
			Delta(_) => "delta"
			BenchWheel(_) => "bench"
			Labels => "labels"
			Slide(_, _) => "slide"
			Dump => "dump"
			Scroll(_) => "scroll"
			ExpectRange(_) => "expect-range"
			ExpectRows(_, _) => "expect-rows"
			ExpectViews(_) => "expect-views"
			ExpectAppKit(_) => "expect-appkit"
			ExpectAnim(_, _) => "expect-anim"
			ExpectLeaving(_) => "expect-leaving"
			Frame(_) => "frame"
			StepSource(_) => "step-source"
			ExpectSurfaces(_) => "expect-surfaces"
			ExpectScene(_, _) => "expect-scene"
			Menu(_) => "menu"
			ContextMenu(_, _) => "context-menu"
			MenuButton(_, _) => "menu-button"
			StatusItem(_) => "status-item"
			ExpectMenuItem(_) => "expect-menu-item"
			Quit => "quit"
			AnswerQuestion(_) => "answer-question"
			ExpectQuit(_) => "expect-quit"
			Reopen => "reopen"
			ExpectRunning => "expect-running"
			WorkerPool(_) => "worker-pool"
			AwaitWork => "await-work"
			ExpectWorkers(_) => "expect-workers"
			Files(_) => "files"
			Drop(_) => "drop"
			Reload => "reload"
			ExpectStorage(_, _) => "expect-storage"
			ExpectNoStorage(_) => "expect-no-storage"
			StorageChanged(_) => "storage-changed"
			ExpectSaved(_, _) => "expect-saved"
			ExpectCss(_) => "expect-css"
			ExpectAnimating(_) => "expect-animating"
			ExpectAnimations(_) => "expect-animations"
			ExpectKeyframes(_) => "expect-keyframes"
			ExpectFrames(_) => "expect-frames"
			ExpectScroll(_) => "expect-scroll"
			ExpectEntry(_, _) => "expect-entry"
			Dispatch(_) => "dispatch"
			HostAnswer(_) => "host-answer"
			HostEvent(_) => "host-event"
			ExpectHost(_) => "expect-host"
			ExpectStatus(_) => "expect-status"
			ExpectHeader(_) => "expect-header"
			ExpectBodyHas(_) => "expect-body-has"
			ExpectBodyLacks(_) => "expect-body-lacks"
			ExpectHydrated => "expect-hydrated"
			ExpectAdopted => "expect-adopted"
			Host(_) => "host"
		}

	## A check: every check is named `expect-...`, and so is a host step's
	## check (`(host expect ...)`, which `until` repeats as the old
	## `until MS expect ...` did).
	is_check : Step -> Bool
	is_check = |step|
		match step {
			Host({ words, .. }) => words.first() == Ok("expect")
			_ => Step.name(step).starts_with("expect-")
		}

	## An action step: a step that can make the app work, which starts the window of the next
	## `expect-react` (docs/BOINK_SPECS.md 17). Every step but a check (`is_check`, `until`'s
	## included), a mark (`mark-node`, `mark`, `delta`), a report of the host (`labels`,
	## `screenshot`, `dump`) and a staged answer (`stub-http`, `stub-http-reject`,
	## `answer-port`, `answer-js`, `host-answer`). The Blitz and DVUI drivers apply the same rule to their step words
	## (`specsteps.rs`, `specsteps.zig`: `acts`).
	is_action : Step -> Bool
	is_action = |step|
		if Step.is_check(step) {
			Bool.False
		} else {
			match step {
				Until(_) | MarkNode(_, _) | Mark(_) | Delta(_) | Labels | Screenshot(_) | Dump | StubHttp(_) | StubHttpReject(_) | AnswerPort(_) | AnswerJs(_) | HostAnswer(_) => Bool.False
				_ => Bool.True
			}
		}

	## An `expect-react` checkpoint: a runner's loop takes it (its `react` lines follow its
	## verdict line).
	is_checkpoint : Step -> Bool
	is_checkpoint = |step|
		match step {
			ExpectReact(_) => Bool.True
			_ => Bool.False
		}

	## The kinds of an `expect-react` checkpoint (docs/BOINK_SPECS.md 17.2), in the order of
	## its `react` lines: the engine's counters (`calls` hole and keys calls, `keys` the keys
	## they gave, `ix` index passes, `awaits` await tasks started, `settles` await parts
	## swapped in, `updates` refreshes and settles), the host's (`writes` tree or DOM ops
	## applied; `starts`, `cancels`, `ends` of the task layer's tasks), the gauges (`running`
	## tasks, `blocks` live blocks: a value at the checkpoint, not a difference), and `holes`,
	## the calls per hole bucket (`hole KIND READS N` lines). A runner that cannot count a
	## kind prints `refused KIND # reason` in its place. `law` and `check` (the render law and
	## the debug check) are always there and are no kind of this list.
	react_kinds : List({ name : Str, gauge : Bool })
	react_kinds = [
		{ name: "calls", gauge: Bool.False },
		{ name: "keys", gauge: Bool.False },
		{ name: "ix", gauge: Bool.False },
		{ name: "awaits", gauge: Bool.False },
		{ name: "settles", gauge: Bool.False },
		{ name: "updates", gauge: Bool.False },
		{ name: "writes", gauge: Bool.False },
		{ name: "starts", gauge: Bool.False },
		{ name: "cancels", gauge: Bool.False },
		{ name: "ends", gauge: Bool.False },
		{ name: "running", gauge: Bool.True },
		{ name: "blocks", gauge: Bool.True },
		{ name: "holes", gauge: Bool.False },
	]

	## `(expect-react "NAME" [:at-most KIND...] [:skip KIND...])`, each keyword once, in
	## either order; on a line `expect-react "NAME" [:at-most KIND...] [:skip KIND...]`. A
	## gauge is never at most (it is a value, not a difference); `all` (at most) names every
	## delta kind; a kind is in one list at most, once.
	react : Cur -> Try((Step, Cur), Scm.Problem)
	react = |c| {
		(n, c1) = Step.name_text(c, "the checkpoint name")?
		var $c = c1
		var $at_most = []
		var $skip = []
		var $seen = []
		while Step.has_more($c) {
			(i, ck) = Step.item($c, ":at-most or :skip")?
			kw = match i {
				F(sx) => Scm.symbol(sx, ":at-most or :skip")?
				T(t) => t.text
			}
			if kw != ":at-most" and kw != ":skip" {
				return Err(Scm.bad(Step.sx_of(i), "expect-react takes :at-most KIND... and :skip KIND..., got ${kw}"))
			}
			if $seen.contains(kw) {
				return Err(Scm.bad(Step.sx_of(i), "${kw} is given twice"))
			}
			$seen = $seen.append(kw)
			var $kinds = []
			$c = ck
			var $more = Bool.True
			while $more and Step.has_more($c) {
				(j, cj) = Step.item($c, "a kind")?
				k = match j {
					F(sx) => Scm.symbol(sx, "a kind")?
					T(t) => t.text
				}
				if k.starts_with(":") {
					$more = Bool.False
				} else {
					at = Step.sx_of(j)
					known = Step.react_kinds.find_first(|r| r.name == k)
					match known {
						Ok(r) if r.gauge and kw == ":at-most" => return Err(Scm.bad(at, "${k} is a gauge (a value at the checkpoint): :at-most is for the counts of a window"))
						Ok(_) => {}
						Err(_) if k == "all" and kw == ":at-most" => {}
						Err(_) => return Err(Scm.bad(at, "unknown kind ${k}; expected ${Step.or_list(Step.react_kinds.map(|r| r.name).concat(if (kw == ":at-most") ["all"] else []))}"))
					}
					if $kinds.contains(k) {
						return Err(Scm.bad(at, "${k} is named twice"))
					}
					other = if (kw == ":at-most") $skip else $at_most
					if other.contains(k) {
						return Err(Scm.bad(at, "${k} is at most and skipped; a kind is in one list"))
					}
					$kinds = $kinds.append(k)
					$c = cj
				}
			}
			if $kinds.is_empty() {
				return Err({ pos: Scm.pos_of(Step.sx_of(i)), message: "${kw} names at least one kind" })
			}
			if $kinds.contains("all") and $kinds.len() > 1 {
				return Err({ pos: Scm.pos_of(Step.sx_of(i)), message: ":at-most all names every delta kind; it takes no other" })
			}
			if kw == ":at-most" {
				$at_most = $kinds
			} else {
				$skip = $kinds
			}
		}
		Ok((ExpectReact({ name: n, at_most: Step.kind_order($at_most), skip: Step.kind_order($skip) }), $c))
	}

	## Kinds in the order of `react_kinds` (`all` first).
	kind_order : List(Str) -> List(Str)
	kind_order = |ks| ["all"].concat(Step.react_kinds.map(|r| r.name)).keep_if(|k| ks.contains(k))

	## A host step, which only an `only` block may hold.
	is_host : Step -> Bool
	is_host = |step|
		match step {
			Until({ check, .. }) => Step.is_host(check)
			_ => Step.host_steps.contains(Step.name(step))
		}

	host_steps : List(Str)
	host_steps = ["ime", "drag", "screenshot", "mark", "delta", "bench", "labels", "slide", "dump", "expect-anim", "expect-leaving", "expect-rows", "expect-views", "expect-appkit", "frame", "step-source", "expect-surfaces", "expect-scene", "menu", "context-menu", "menu-button", "expect-menu-item", "status-item", "quit", "answer-question", "expect-quit", "reopen", "expect-running", "worker-pool", "await-work", "expect-workers", "host", "dispatch"]

	## The host lines the web runner reads (`(only web (host ...))`): the test hooks of
	## the old tests/e2e/parity.mjs that no other runner has. `resub` replays, in one
	## update, an UNSUB and a SUB of the colour scheme subscription's id twice
	## (platforms/web/www/test-resub.js; docs/BOINK_SPECS.md 6.7).
	## `static HTML` makes the static render HTML for the law (platforms/web/www/test-template.js), and
	## `expect static WANT` the page's `window.__ran` (XS1 h). `expect running N`
	## (the task layer's line on Blitz and DVUI) counts the running tasks (`app.tasks()`).
	## The field lines of the Blitz harness (JF1): `type SEL "text"` (a key press per
	## character), `clipboard "text"` (what Ctrl+V pastes) and `expect selection SEL A B`
	## (the field's selection in characters), so a parity spec has one line for both runners.
	## The restarts after a trap (KT6): `expect restarts N` (`app.restarts`) and
	## `expect fatal TEXT`, the calls of the page's `onFatal` so far, each `trap` (a wasm
	## trap) or the error, joined by commas ("" for none). `expect jspi present|absent`: JSPI
	## in the page (RD1a; a page URL with `nojspi` gets platforms/web/www/test-nojspi.js).
	## `expect locks NAMES`: the Web Locks the origin holds (`io.exclusive!`, ST10), each name without
	## the app's prefix, comma-joined; a name without a prefix reads `unprefixed NAME`.
	web_host : List(Str) -> Bool
	web_host = |words|
		match words {
			["resub"] => Bool.True
			["tape", "record"] | ["tape", "save", _] | ["tape", "play", _] => Bool.True
			["tape", "play", _, ms] => U64.from_str(ms).is_ok()
			["tape", "advance", n, ms] => U64.from_str(n).is_ok() and U64.from_str(ms).is_ok()
			["expect", "tape-turns", n] => U64.from_str(n).is_ok()
			["template", _, _, _] => Bool.True
			["static", _] | ["expect", "static", _] => Bool.True
			["expect", "running", n] | ["expect", "restarts", n] => U64.from_str(n).is_ok()
			# The frame counters (BOINK_SPECS 6.23).
			["frame-stats", "reset"] => Bool.True
			["expect", "frame-stats", _, n] | ["expect", "frame-stats", _, "max", n] => U64.from_str(n).is_ok()
			# The copy counters of perf-010 (BOINK_SPECS 6.25): state lists (T5), the frame boundary
			# (T7) and the service steps (T4).
			["expect", "state-lists", _, n] | ["expect", "state-lists", _, "max", n] => U64.from_str(n).is_ok()
			["expect", "copies", _, n] | ["expect", "copies", _, "max", n] => U64.from_str(n).is_ok()
			["service-stats", "reset"] => Bool.True
			["expect", "service-stats", _, n] | ["expect", "service-stats", _, "max", n] => U64.from_str(n).is_ok()
			["expect", "fatal", _] | ["expect", "live", _] | ["expect", "locks", _] => Bool.True
			["expect", "jspi", w] => w == "present" or w == "absent"
			["type", _, _] | ["clipboard", _] => Bool.True
			["expect", "selection", _, a, z] => U64.from_str(a).is_ok() and U64.from_str(z).is_ok()
			# The boot hold of a served page (BOINK_SPECS 6.18, JF3).
			["release-boot"] | ["page-script", _] | ["expect-log", _] => Bool.True
			["expect-repairs", n] => U64.from_str(n).is_ok()
			# EV2: a real finger, clicks in one task with the text at once, a wheel of lines.
			["touch-drag", _, _] | ["click-now", _, _, _] => Bool.True
			["wheel-lines", _, n] => I64.from_str(n).is_ok()
			# The router (F1): `watch-rejections` counts the page's unhandled promise rejections, `expect-rejections N`
			# (`some`: at least one) reads the count, `back-fast N` is N `history.back()` in one task, `smooth` (`scroll-behavior: smooth` on the page), `click-smooth SEL Y` (a click that must not have scrolled to Y yet when it returns), `scroll-to SEL X Y` (an element's own scroll), `hide SEL` and `show SEL`
			# take an element out of the page and put it back (a late layout), `break-scroll` makes `window.scrollTo` throw, `set-hash FRAGMENT` is a typed address.
			["watch-rejections"] | ["break-scroll"] | ["set-hash", _] | ["hide", _] | ["show", _] => Bool.True
			["smooth"] => Bool.True
			["click-smooth", _, y] => U64.from_str(y).is_ok()
			["scroll-to", _, x, y] => U64.from_str(x).is_ok() and U64.from_str(y).is_ok()
			["expect-rejections", n] => n == "some" or U64.from_str(n).is_ok()
			["back-fast", n] => U64.from_str(n).is_ok()
			_ => Bool.False
		}

	setup_name : Setup -> Str
	setup_name = |s|
		match s {
			App(_) => "app"
			Args(_) => "args"
			Seed(_) => "seed"
			InitialLocation(_) => "initial-location"
			File(_) => "file"
			Storage({ area: Local, .. }) => "local-storage"
			Storage({ area: Session, .. }) => "session-storage"
			Page(_) => "page"
			Hosts(_) => "hosts"
			Bare => "bare"
			Folder(_) => "folder"
		}

	# ------------------------------------------------------------ the cursor

	## A token of a step line: its text (quotes removed) and position.
	Tok : { text : Str, pos : Scm.Pos }

	## The arguments a step reads: a form's or a line's.
	Src : [Forms(List(Scm.Sx)), Toks(List(Tok))]

	## The reader of one step's arguments. `nth` is the line's `@n`.
	Cur : { src : Src, at : U64, name : Str, pos : Scm.Pos, nth : [Unique, Nth(U64)], used_nth : Bool }

	Item : [F(Scm.Sx), T(Tok)]

	item : Cur, Str -> Try((Item, Cur), Scm.Problem)
	item = |c, what| {
		next = { ..c, at: c.at + 1 }
		missing = { pos: c.pos, message: "${c.name} needs ${what}" }
		match c.src {
			Forms(xs) =>
				match xs.get(c.at) {
					Ok(sx) => Ok((F(sx), next))
					Err(_) => Err(missing)
				}
			Toks(ts) =>
				match ts.get(c.at) {
					Ok(t) => Ok((T(t), next))
					Err(_) => Err(missing)
				}
		}
	}

	## The Sx a token means, for the number and boolean checks.
	sx_of : Item -> Scm.Sx
	sx_of = |i|
		match i {
			F(sx) => sx
			T(t) => Scm.atom(t.text, t.pos)
		}

	has_more : Cur -> Bool
	has_more = |c|
		match c.src {
			Forms(xs) => c.at < xs.len()
			Toks(ts) => c.at < ts.len()
		}

	## No argument is left.
	done : Cur -> Try({}, Scm.Problem)
	done = |c|
		match Step.item(c, "") {
			Ok((F(sx), _)) => Err(Scm.bad(sx, "${c.name} has an extra argument ${Scm.show(sx)}"))
			Ok((T(t), _)) => Err({ pos: t.pos, message: "${c.name} has an extra argument ${t.text}" })
			Err(_) => Ok({})
		}

	text : Cur, Str -> Try((Str, Cur), Scm.Problem)
	text = |c, what| {
		(i, c1) = Step.item(c, what)?
		s = match i {
			F(sx) => Scm.string(sx, what)?
			T(t) => t.text
		}
		Ok((s, c1))
	}

	## A text that must not be empty.
	name_text : Cur, Str -> Try((Str, Cur), Scm.Problem)
	name_text = |c, what| {
		(i, c1) = Step.item(c, what)?
		s = match i {
			F(sx) => Scm.string(sx, what)?
			T(t) => t.text
		}
		if s == "" {
			return Err(Scm.bad(Step.sx_of(i), "${what} must not be empty"))
		}
		Ok((s, c1))
	}

	word : Cur, Str -> Try((Str, Cur), Scm.Problem)
	word = |c, what| {
		(i, c1) = Step.item(c, what)?
		s = match i {
			F(sx) => Scm.symbol(sx, what)?
			T(t) => t.text
		}
		Ok((s, c1))
	}

	## One of a few bare words.
	choice : Cur, Str, List((Str, a)) -> Try((a, Cur), Scm.Problem)
	choice = |c, what, options| {
		(i, c1) = Step.item(c, what)?
		w = match i {
			F(sx) => Scm.symbol(sx, what)?
			T(t) => t.text
		}
		match options.find_first(|(n, _)| n == w) {
			Ok((_, v)) => Ok((v, c1))
			Err(_) => {
				names = options.map(|(n, _)| n)
				Err(Scm.bad(Step.sx_of(i), "unknown ${what} ${w}; expected ${Step.or_list(names)}"))
			}
		}
	}

	## `a, b or c`.
	or_list : List(Str) -> Str
	or_list = |names|
		match names {
			[] => ""
			[one] => one
			_ => "${Str.join_with(names.drop_last(1), ", ")} or ${names.last() ?? ""}"
		}

	uint : Cur, Str -> Try((U64, Cur), Scm.Problem)
	uint = |c, what| {
		(i, c1) = Step.item(c, what)?
		Ok((Scm.unsigned(Step.sx_of(i), what)?, c1))
	}

	## A one-based ordinal.
	ordinal : Cur, Str -> Try((U64, Cur), Scm.Problem)
	ordinal = |c, what| {
		(i, c1) = Step.item(c, what)?
		n = Scm.unsigned(Step.sx_of(i), what)?
		if n == 0 {
			return Err(Scm.bad(Step.sx_of(i), "${what} is one-based"))
		}
		Ok((n, c1))
	}

	int : Cur, Str -> Try((I64, Cur), Scm.Problem)
	int = |c, what| {
		(i, c1) = Step.item(c, what)?
		Ok((Scm.integer(Step.sx_of(i), what)?, c1))
	}

	dec : Cur, Str -> Try((Dec, Cur), Scm.Problem)
	dec = |c, what| {
		(i, c1) = Step.item(c, what)?
		Ok((Scm.decimal(Step.sx_of(i), what)?, c1))
	}

	boolean : Cur, Str -> Try((Bool, Cur), Scm.Problem)
	boolean = |c, what| {
		(i, c1) = Step.item(c, what)?
		Ok((Scm.boolean(Step.sx_of(i), what)?, c1))
	}

	## The texts left, zero or more.
	texts : Cur, Str -> Try((List(Str), Cur), Scm.Problem)
	texts = |c, what| {
		var $c = c
		var $out = []
		while Step.has_more($c) {
			(s, next) = Step.text($c, what)?
			$out = $out.append(s)
			$c = next
		}
		Ok(($out, $c))
	}

	## A locator: a form `(label "x" :nth 2)`, or on a line the tokens
	## `label "x"` with the line's `@n`.
	loc : Cur -> Try((Loc, Cur), Scm.Problem)
	loc = |c| {
		(i, c1) = Step.item(c, "a locator")?
		match i {
			F(sx) => Ok((Step.locator(sx)?, c1))
			T(t) => {
				kind = t.text
				(by, c2) = if kind == "role" {
					(role, ca) = Step.word(c1, "the role")?
					Step.check_role(role, t.pos)?
					(n, cb) = Step.text(ca, "the accessible name")?
					(Role({ role, name: n }), cb)
				} else {
					make = Step.loc_kind(kind) ? |_| { pos: t.pos, message: Step.unknown_kind(kind) }
					(v, ca) = Step.text(c1, "the ${kind} value")?
					(make(v), ca)
				}
				Ok(({ by, nth: c.nth }, { ..c2, used_nth: Bool.True }))
			}
		}
	}

	loc_kind : Str -> Try((Str -> By), [NotAKind])
	loc_kind = |kind|
		match kind {
			"label" => Ok(|v| Label(v))
			"text" => Ok(|v| Text(v))
			"test-id" => Ok(|v| TestId(v))
			"css" => Ok(|v| Css(v))
			_ => Err(NotAKind)
		}

	unknown_kind : Str -> Str
	unknown_kind = |kind| "unknown locator kind ${kind}; expected role, label, text, test-id or css"

	## An ARIA role is lowercase letters.
	check_role : Str, Scm.Pos -> Try({}, Scm.Problem)
	check_role = |role, pos|
		if role != "" and role.to_utf8().all(|b| b >= 'a' and b <= 'z') {
			Ok({})
		} else {
			Err({ pos, message: "a role is a word of lowercase letters, got ${role}" })
		}

	## `(role ROLE :name "NAME")`, `(label "T")`, `(text "T")`,
	## `(test-id "T")`, `(css "SEL")`, each with an optional `:nth K`.
	locator : Scm.Sx -> Try(Loc, Scm.Problem)
	locator = |sx| {
		items = match sx {
			List(xs, _) => xs
			_ => return Err(Scm.bad(sx, "expected a locator such as (label \"Email\"), got ${Scm.show(sx)}"))
		}
		kind = match items.get(0) {
			Ok(Sym(k, _)) => k
			_ => return Err(Scm.bad(sx, "a locator starts with role, label, text, test-id or css"))
		}
		if kind == "role" {
			role_shape = "a role locator is (role ROLE :name \"NAME\"), optionally with :nth K"
			r = items.get(1) ? |_| Scm.bad(sx, role_shape)
			role = match r {
				Sym(s, _) => s
				Str(s, _) => s
				_ => return Err(Scm.bad(r, "a role is a bare word"))
			}
			Step.check_role(role, Scm.pos_of(r))?
			fields = Scm.keywords(sx, items.drop_first(2))?
			n = match fields.find_first(|f| f.key == ":name") {
				Ok(f) => Scm.string(f.value, "the accessible name")?
				Err(_) => return Err(Scm.bad(sx, role_shape))
			}
			nth = Step.nth_of(fields, 2)?
			Ok({ by: Role({ role, name: n }), nth })
		} else {
			make = Step.loc_kind(kind) ? |_| Scm.bad(sx, Step.unknown_kind(kind))
			v = match items.get(1) {
				Ok(Str(s, _)) => s
				_ => return Err(Scm.bad(sx, "a ${kind} locator is (${kind} \"VALUE\"), optionally with :nth K"))
			}
			fields = Scm.keywords(sx, items.drop_first(2))?
			nth = Step.nth_of(fields, 1)?
			Ok({ by: make(v), nth })
		}
	}

	## `:nth K`, and no keyword but those the locator allows (`allowed`:
	## 1 for `:nth`, 2 for `:name` and `:nth`).
	nth_of : List({ key : Str, value : Scm.Sx }), U64 -> Try([Unique, Nth(U64)], Scm.Problem)
	nth_of = |fields, allowed| {
		for f in fields {
			if f.key != ":nth" and !(allowed == 2 and f.key == ":name") {
				return Err(Scm.bad(f.value, "unknown locator option ${f.key}; expected ${if (allowed == 2) ":name or :nth" else ":nth"}"))
			}
		}
		match fields.find_first(|f| f.key == ":nth") {
			Ok(f) => Ok(Nth(Scm.unsigned(f.value, ":nth")?))
			Err(_) => Ok(Unique)
		}
	}

	## A key chord: `Primary+`, `Control+`, `Alt+`, `Shift+`, `Meta+` (each once), a key.
	chord : Str, Scm.Pos -> Try(Chord, Scm.Problem)
	chord = |text0, pos| {
		var $rest = text0
		var $mods = []
		var $guard = 0.U64
		while $guard < 8 {
			$guard = $guard + 1
			rest = $rest
			match ["Primary", "Control", "Alt", "Shift", "Meta"].find_first(|m| rest.starts_with("${m}+") and rest != "${m}+") {
				Err(_) => break
				Ok(modifier) => {
					if $mods.contains(modifier) {
						return Err({ pos, message: "press repeats ${modifier}" })
					}
					$mods = $mods.append(modifier)
					$rest = $rest.drop_prefix("${modifier}+")
				}
			}
		}
		if $rest == "" {
			return Err({ pos, message: "press needs a key, got \"${text0}\"" })
		}
		Ok({ ctrl: $mods.contains("Control"), alt: $mods.contains("Alt"), shift: $mods.contains("Shift"), meta: $mods.contains("Meta"), primary: $mods.contains("Primary"), key: $rest })
	}

	## The text of a chord: modifiers in the order Primary, Control, Alt, Shift, Meta.
	chord_text : Chord -> Str
	chord_text = |k| {
		mods = [(k.primary, "Primary+"), (k.ctrl, "Control+"), (k.alt, "Alt+"), (k.shift, "Shift+"), (k.meta, "Meta+")]
		prefix = mods.keep_if(|(held, _)| held).map(|(_, s)| s)
		"${Str.join_with(prefix, "")}${k.key}"
	}

	## The key value of a chord's key: `Space` is " " (`KeyboardEvent.key`).
	key_value : Str -> Str
	key_value = |k| if (k == "Space") " " else k

	## The physical key (`KeyboardEvent.code`) a runner gives a key value when the step has
	## no `:code`: the US place of a letter or digit, `Space`, else the key value itself.
	key_code : Str -> Str
	key_code = |k|
		match k.to_utf8() {
			[b] if b >= 'a' and b <= 'z' => "Key${Str.from_utf8_lossy([b - 32])}"
			[b] if b >= 'A' and b <= 'Z' => "Key${k}"
			[b] if b >= '0' and b <= '9' => "Digit${k}"
			[' '] => "Space"
			_ => k
		}

	# ------------------------------------------------------------ the table

	Arity : [Exactly(U64), Between(U64, U64), Any]

	Form : { name : Str, arity : Arity, parse : Cur -> Try((Step, Cur), Scm.Problem) }

	## One step from a `.scm` form.
	form : Scm.Sx -> Try(Step, Scm.Problem)
	form = |sx| {
		(xs, pos) = match sx {
			List(items, p) => (items, p)
			_ => return Err(Scm.bad(sx, "a step is a (NAME ...) form, got ${Scm.show(sx)}"))
		}
		head = xs.get(0) ? |_| { pos, message: "a step is a (NAME ...) form, got ()" }
		n = match head {
			Sym(s, _) => s
			_ => return Err(Scm.bad(head, "a step starts with its name, got ${Scm.show(head)}"))
		}
		if n == "only" {
			return Err({ pos, message: "only blocks do not nest" })
		}
		entry = Step.forms.find_first(|f| f.name == n) ? |_| { pos, message: "unknown step ${n}" }
		args = xs.drop_first(1)
		Step.check_arity(sx, entry.arity, args.len())?
		(step, c) = (entry.parse)({ src: Forms(args), at: 0, name: n, pos, nth: Unique, used_nth: Bool.False })?
		Step.done(c)?
		Ok(step)
	}

	check_arity : Scm.Sx, Arity, U64 -> Try({}, Scm.Problem)
	check_arity = |sx, arity, got| {
		n = Scm.head_of(sx)
		match arity {
			Exactly(k) if k != got => Err(Scm.bad(sx, "${n} takes ${k.to_str()} argument(s), got ${got.to_str()}"))
			Between(lo, hi) if got < lo or got > hi => Err(Scm.bad(sx, "${n} takes ${lo.to_str()} to ${hi.to_str()} arguments, got ${got.to_str()}"))
			_ => Ok({})
		}
	}

	## One step from the tokens of a step line (after any `only` prefix):
	## the name, its arguments and the line's `@n`.
	line : List(Tok), [Unique, Nth(U64)], Scm.Pos -> Try(Step, Scm.Problem)
	line = |toks, nth, pos| {
		(step, c) = Step.line_cur(toks, nth, pos)?
		Step.done(c)?
		if !c.used_nth {
			match nth {
				Nth(k) => return Err({ pos, message: "@${k.to_str()} without a locator" })
				Unique => {}
			}
		}
		Ok(step)
	}

	line_cur : List(Tok), [Unique, Nth(U64)], Scm.Pos -> Try((Step, Cur), Scm.Problem)
	line_cur = |toks, nth, pos| {
		head = toks.first() ? |_| { pos, message: "an empty step line" }
		entry = Step.forms.find_first(|f| f.name == head.text) ? |_| { pos: head.pos, message: "unknown step ${head.text}" }
		(entry.parse)({ src: Toks(toks.drop_first(1)), at: 0, name: head.text, pos: head.pos, nth, used_nth: Bool.False })
	}

	## The nested check of `until`: the next form, or the rest of the line.
	nested : Cur -> Try((Step, Cur), Scm.Problem)
	nested = |c|
		match c.src {
			Forms(_) => {
				(i, c1) = Step.item(c, "a check")?
				sx = Step.sx_of(i)
				match sx {
					List([Sym("only", _), ..], p) => Err({ pos: p, message: "until repeats a check (an expect- step), got only" })
					_ => Ok((Step.form(sx)?, c1))
				}
			}
			Toks(ts) => {
				rest = ts.drop_first(c.at)
				(step, inner) = Step.line_cur(rest, c.nth, c.pos)?
				Step.done(inner)?
				Ok((step, { ..c, at: ts.len(), used_nth: c.used_nth or inner.used_nth }))
			}
		}

	## A step of one locator.
	on : (Loc -> Step) -> (Cur -> Try((Step, Cur), Scm.Problem))
	on = |make| |c| {
		(l, c1) = Step.loc(c)?
		Ok((make(l), c1))
	}

	## A pointer step: a locator, then the options it allows (`ptr_opts`).
	pointer : (Loc, Ptr -> Step), List(Str) -> (Cur -> Try((Step, Cur), Scm.Problem))
	pointer = |make, allowed| |c| {
		(l, c1) = Step.loc(c)?
		(o, c2) = Step.ptr_opts(c1, allowed)?
		Ok((make(l, o), c2))
	}

	## The pointer options left on the step, in any order, each once, only those of `allowed`:
	## `:button primary|middle|secondary|back|forward`, `:mods "Primary+Shift"` (the names of a
	## chord), `:kind mouse|pen|touch`, `:pressure 0.5` (0 to 1), `:clicks N` (the click count
	## of the event), `:id N` (the pointer id) and `:zoom` (a wheel that is a pinch).
	ptr_opts : Cur, List(Str) -> Try((Ptr, Cur), Scm.Problem)
	ptr_opts = |c, allowed| {
		var $c = c
		var $o = Step.ptr0
		var $seen = []
		while Step.has_more($c) {
			(i, co) = Step.item($c, "an option")?
			at = Step.sx_of(i)
			opt = match i {
				F(sx) => Scm.symbol(sx, "an option")?
				T(t) => t.text
			}
			if !allowed.contains(opt) {
				return Err(Scm.bad(at, "${c.name} takes ${Str.join_with(allowed, ", ")}, got ${opt}"))
			}
			if $seen.contains(opt) {
				return Err(Scm.bad(at, "${opt} is given twice"))
			}
			$seen = $seen.append(opt)
			$c = co
			match opt {
				":button" => {
					(b, cv) = Step.choice($c, ":button", [("primary", Primary), ("middle", Middle), ("secondary", Secondary), ("back", Back), ("forward", Forward)])?
					$o = { ..$o, button: b }
					$c = cv
				}
				":mods" => {
					(t, cv) = Step.text($c, ":mods")?
					names = ["Primary", "Control", "Alt", "Shift", "Meta"]
					given = t.split_on("+")
					for m in given {
						if !names.contains(m) {
							return Err(Scm.bad(at, ":mods names ${Step.or_list(names)} joined by +, got \"${t}\""))
						}
					}
					if given.len() != names.keep_if(|m| given.contains(m)).len() {
						return Err(Scm.bad(at, ":mods names a modifier twice: \"${t}\""))
					}
					$o = { ..$o, mods: names.keep_if(|m| given.contains(m)) }
					$c = cv
				}
				":kind" => {
					(k, cv) = Step.choice($c, ":kind", [("mouse", Mouse), ("pen", Pen), ("touch", Touch)])?
					$o = { ..$o, kind: k }
					$c = cv
				}
				":pressure" => {
					(p, cv) = Step.dec($c, ":pressure")?
					if p < 0 or p > 1 {
						return Err(Scm.bad(at, ":pressure is 0 to 1"))
					}
					$o = { ..$o, pressure: Set(p) }
					$c = cv
				}
				":clicks" => {
					(n, cv) = Step.ordinal($c, ":clicks")?
					$o = { ..$o, clicks: n }
					$c = cv
				}
				":id" => {
					(n, cv) = Step.ordinal($c, ":id")?
					$o = { ..$o, id: n }
					$c = cv
				}
				_ => {
					$o = { ..$o, zoom: Bool.True }
				}
			}
		}
		Ok(($o, $c))
	}

	## `(long-press LOC)` or `(long-press LOC :ms N)`: how long the touch is held.
	long_press : Cur -> Try((Step, Cur), Scm.Problem)
	long_press = |c| {
		(l, c1) = Step.loc(c)?
		if !Step.has_more(c1) {
			return Ok((LongPress(l, 500), c1))
		}
		(i, c2) = Step.item(c1, "an option")?
		opt = match i {
			F(sx) => Scm.symbol(sx, "an option")?
			T(t) => t.text
		}
		if opt != ":ms" {
			return Err(Scm.bad(Step.sx_of(i), "long-press takes :ms, got ${opt}"))
		}
		(ms, c3) = Step.uint(c2, ":ms")?
		Ok((LongPress(l, ms), c3))
	}

	## A step of a locator and a text.
	on_text : (Loc, Str -> Step), Str -> (Cur -> Try((Step, Cur), Scm.Problem))
	on_text = |make, what| |c| {
		(l, c1) = Step.loc(c)?
		(t, c2) = Step.text(c1, what)?
		Ok((make(l, t), c2))
	}

	## A step of a locator and a boolean.
	on_bool : (Loc, Bool -> Step) -> (Cur -> Try((Step, Cur), Scm.Problem))
	on_bool = |make| |c| {
		(l, c1) = Step.loc(c)?
		(b, c2) = Step.boolean(c1, "the expected value")?
		Ok((make(l, b), c2))
	}

	## A step of a count.
	count : (U64 -> Step), Str -> (Cur -> Try((Step, Cur), Scm.Problem))
	count = |make, what| |c| {
		(n, c1) = Step.uint(c, what)?
		Ok((make(n), c1))
	}

	## A step of a text.
	one_text : (Str -> Step), Str -> (Cur -> Try((Step, Cur), Scm.Problem))
	one_text = |make, what| |c| {
		(t, c1) = Step.text(c, what)?
		Ok((make(t), c1))
	}

	## A step of no argument.
	bare : Step -> (Cur -> Try((Step, Cur), Scm.Problem))
	bare = |step| |c| Ok((step, c))

	## A location: a path on the app's origin.
	location : Cur -> Try((Str, Cur), Scm.Problem)
	location = |c| {
		(i, c1) = Step.item(c, "a location")?
		s = match i {
			F(sx) => Scm.string(sx, "a location")?
			T(t) => t.text
		}
		if !s.starts_with("/") {
			return Err(Scm.bad(Step.sx_of(i), "a location starts with /, got \"${s}\""))
		}
		Ok((s, c1))
	}

	## The URL of a served-page check: a path on the run's base URL (`/...`) or
	## an absolute `http://` or `https://` URL.
	url_arg : Cur -> Try((Str, Cur), Scm.Problem)
	url_arg = |c| {
		(i, c1) = Step.item(c, "a URL")?
		s = match i {
			F(sx) => Scm.string(sx, "a URL")?
			T(t) => t.text
		}
		if !(s.starts_with("/") or s.starts_with("http://") or s.starts_with("https://")) {
			return Err(Scm.bad(Step.sx_of(i), "a URL is a path on the run's base URL (/...) or an http:// or https:// URL, got \"${s}\""))
		}
		Ok((s, c1))
	}

	## A served-page check of a URL and a text that must not be empty.
	on_url : ({ url : Str, text : Str } -> Step) -> (Cur -> Try((Step, Cur), Scm.Problem))
	on_url = |make| |c| {
		(u, c1) = Step.url_arg(c)?
		(t, c2) = Step.name_text(c1, "the text")?
		Ok((make({ url: u, text: t }), c2))
	}

	## `(hosts HOST...)`: the runners that run the spec, each once.
	hosts_setup : Cur -> Try((Setup, Cur), Scm.Problem)
	hosts_setup = |c| {
		var $c = c
		var $out = []
		while Step.has_more($c) {
			(i, next) = Step.item($c, "a host")?
			h = match i {
				F(sx) => Scm.symbol(sx, "a host")?
				T(t) => t.text
			}
			host = Step.host_of(h) ? |_| Scm.bad(Step.sx_of(i), "unknown host ${h}; a host is ${Step.host_list}")
			if $out.contains(host) {
				return Err(Scm.bad(Step.sx_of(i), "host ${h} is named twice"))
			}
			$out = $out.append(host)
			$c = next
		}
		if $out.is_empty() {
			return Err({ pos: c.pos, message: "hosts names at least one host: native, web, blitz, dvui or dvui-walk" })
		}
		Ok((Hosts($out), $c))
	}

	## The period of an interval, 1 to 2147483647 ms.
	period : Cur -> Try((U64, Cur), Scm.Problem)
	period = |c| {
		(i, c1) = Step.item(c, "the period")?
		sx = Step.sx_of(i)
		n = Scm.unsigned(sx, "the period")?
		if n == 0 {
			return Err(Scm.bad(sx, "the period must be at least 1 ms: no interval has a period of 0"))
		}
		if n > 2147483647 {
			return Err(Scm.bad(sx, "the period must be at most 2147483647 ms, the longest an interval can have"))
		}
		Ok((n, c1))
	}

	## `(stub-http "label" :url "..." :status N :body "..." [:headers (("k" "v") ...)]
	## [:after MS] [:chunks ("..." ...) :every MS])`; on a line
	## `stub-http "label" "url" N "body" ["k" "v"]... [:after MS] [:every MS] [:chunks K "..."...]`.
	## `:after` holds the answer for MS of virtual time (the head of a stream); `:chunks` gives
	## a stream's chunks (a request that is not a stream gets them joined, so `:body` is not
	## given with them), each one `:every` MS after the one before.
	stub_http : Cur -> Try((Step, Cur), Scm.Problem)
	stub_http = |c| {
		(label, c1) = Step.name_text(c, "the stub label")?
		match c1.src {
			Forms(xs) => {
				whole = List([Sym(c.name, c.pos)].concat(xs), c.pos)
				fields = Scm.keywords(whole, xs.drop_first(c1.at))?
				known = [":url", ":status", ":body", ":headers", ":after", ":chunks", ":every"]
				for f in fields {
					if !known.contains(f.key) {
						return Err(Scm.bad(whole, "stub-http takes :url, :status, :body and optionally :headers, :after, :chunks and :every, got ${f.key}"))
					}
				}
				url_sx = Scm.required(whole, fields, ":url")?
				url = Scm.string(url_sx, ":url")?
				if url == "" {
					return Err(Scm.bad(url_sx, ":url must not be empty"))
				}
				status_sx = Scm.required(whole, fields, ":status")?
				status = Scm.unsigned(status_sx, ":status")?
				Step.check_status(status, status_sx)?
				headers = match fields.find_first(|f| f.key == ":headers") {
					Ok(f) => Step.header_list(f.value)?
					Err(_) => []
				}
				after = match fields.find_first(|f| f.key == ":after") {
					Ok(f) => Scm.unsigned(f.value, ":after")?
					Err(_) => 0
				}
				every = match fields.find_first(|f| f.key == ":every") {
					Ok(f) => Scm.unsigned(f.value, ":every")?
					Err(_) => 0
				}
				chunked = fields.any(|g| g.key == ":chunks")
				chunks = match fields.find_first(|f| f.key == ":chunks") {
					Ok(f) => Step.chunk_list(f.value)?
					Err(_) => []
				}
				body = match fields.find_first(|f| f.key == ":body") {
					Ok(f) =>
						if chunked {
							return Err(Scm.bad(f.value, ":body and :chunks are alternatives: the chunks are the body"))
						} else {
							Scm.string(f.value, ":body")?
						}
					Err(_) =>
						if chunked {
							Str.join_with(chunks, "")
						} else {
							return Err(Scm.bad(whole, "stub-http needs :body"))
						}
				}
				if every != 0 and !chunked {
					return Err(Scm.bad(whole, ":every spaces the :chunks of a stream: give :chunks"))
				}
				Ok((StubHttp({ label, url, status, body, headers, after, chunks, every }), { ..c1, at: xs.len() }))
			}
			Toks(_) => {
				(url, c2) = Step.name_text(c1, ":url")?
				(i, c3) = Step.item(c2, ":status")?
				status = Scm.unsigned(Step.sx_of(i), ":status")?
				Step.check_status(status, Step.sx_of(i))?
				(body, c4) = Step.text(c3, ":body")?
				var $c = c4
				var $headers = []
				var $after = 0.U64
				var $every = 0.U64
				var $chunks = []
				while Step.has_more($c) {
					(k, ca) = Step.text($c, "a header name or an option")?
					if k == ":after" {
						(n, cb) = Step.uint(ca, ":after")?
						$after = n
						$c = cb
					} else if k == ":every" {
						(n, cb) = Step.uint(ca, ":every")?
						$every = n
						$c = cb
					} else if k == ":chunks" {
						(n, cb) = Step.uint(ca, "the number of chunks")?
						var $cc = cb
						var $got = []
						while $got.len() < n {
							(t, cn) = Step.text($cc, "a chunk")?
							$got = $got.append(t)
							$cc = cn
						}
						$chunks = $got
						$c = $cc
					} else {
						(v, cb) = Step.text(ca, "the value of header ${k}")?
						$headers = $headers.append({ name: k, value: v })
						$c = cb
					}
				}
				Ok((StubHttp({ label, url, status, body, headers: $headers, after: $after, chunks: $chunks, every: $every }), $c))
			}
		}
	}

	## `("chunk" ...)`.
	chunk_list : Scm.Sx -> Try(List(Str), Scm.Problem)
	chunk_list = |sx| {
		items = match sx {
			List(xs, _) => xs
			_ => return Err(Scm.bad(sx, ":chunks is a list of strings"))
		}
		if items.is_empty() {
			return Err(Scm.bad(sx, ":chunks names at least one chunk"))
		}
		var $out = []
		for x in items {
			match x {
				Str(t, _) => {
					$out = $out.append(t)
				}
				_ => return Err(Scm.bad(x, "a chunk is a string"))
			}
		}
		Ok($out)
	}

	## `(expect-request :url "/a" :method "POST" [:header ("name" "value")]... [:body "text"] [:count N])`;
	## on a line `expect-request :url /a :method POST [:header name value]... [:body text] [:count N]`.
	## The requests the app has sent (a stub answered them or holds them) that match: the URL
	## and the method exactly, each :header (the name in any case, the value exactly), the body.
	## Their number is N (1 left out).
	expect_request : Cur -> Try((Step, Cur), Scm.Problem)
	expect_request = |c| {
		var $c = c
		var $url = Err(Missing)
		var $method = Err(Missing)
		var $headers = []
		var $body = Any
		var $count = Err(Missing)
		var $seen = []
		while Step.has_more($c) {
			(i, co) = Step.item($c, "an option")?
			at = Step.sx_of(i)
			opt = match i {
				F(sx) => Scm.symbol(sx, "an option")?
				T(t) => t.text
			}
			if !([":url", ":method", ":header", ":body", ":count"].contains(opt)) {
				return Err(Scm.bad(at, "expect-request takes :url, :method, :header, :body and :count, got ${opt}"))
			}
			if opt != ":header" and $seen.contains(opt) {
				return Err(Scm.bad(at, "${opt} is given twice"))
			}
			$seen = $seen.append(opt)
			$c = co
			match opt {
				":url" => {
					(u, cv) = Step.name_text($c, ":url")?
					$url = Ok(u)
					$c = cv
				}
				":method" => {
					(m, cv) = Step.name_text($c, ":method")?
					$method = Ok(m)
					$c = cv
				}
				":header" =>
					match $c.src {
						Forms(_) => {
							(hi, cv) = Step.item($c, ":header")?
							match Step.sx_of(hi) {
								List([Str(k, _), Str(v, _)], _) => {
									$headers = $headers.append({ name: k, value: v })
									$c = cv
								}
								bad => return Err(Scm.bad(bad, ":header is (\"name\" \"value\")"))
							}
						}
						Toks(_) => {
							(k, ca) = Step.text($c, "a header name")?
							(v, cb) = Step.text(ca, "the value of header ${k}")?
							$headers = $headers.append({ name: k, value: v })
							$c = cb
						}
					}
				":body" => {
					(b, cv) = Step.text($c, ":body")?
					$body = Is(b)
					$c = cv
				}
				_ => {
					(n, cv) = Step.uint($c, ":count")?
					$count = Ok(n)
					$c = cv
				}
			}
		}
		url = match $url {
			Ok(u) => u
			Err(_) => return Err({ pos: c.pos, message: "expect-request needs :url" })
		}
		method = match $method {
			Ok(m) => m
			Err(_) => return Err({ pos: c.pos, message: "expect-request needs :method" })
		}
		Ok((ExpectRequest({ url, method, headers: $headers, body: $body, count: $count ?? 1 }), $c))
	}

	check_status : U64, Scm.Sx -> Try({}, Scm.Problem)
	check_status = |status, sx|
		if status < 100 or status > 999 {
			Err(Scm.bad(sx, ":status must be 100 to 999"))
		} else {
			Ok({})
		}

	## `(("name" "value") ...)`.
	header_list : Scm.Sx -> Try(List({ name : Str, value : Str }), Scm.Problem)
	header_list = |sx| {
		pairs = match sx {
			List(xs, _) => xs
			_ => return Err(Scm.bad(sx, ":headers is a list of (\"name\" \"value\") pairs"))
		}
		var $out = []
		for p in pairs {
			match p {
				List([Str(k, _), Str(v, _)], _) => {
					$out = $out.append({ name: k, value: v })
				}
				_ => return Err(Scm.bad(p, "a header is (\"name\" \"value\")"))
			}
		}
		Ok($out)
	}

	## `(stub-http-reject "label" :kind network|timeout :detail "...")`; on a
	## line `stub-http-reject "label" KIND "detail"`.
	stub_reject : Cur -> Try((Step, Cur), Scm.Problem)
	stub_reject = |c| {
		(label, c1) = Step.name_text(c, "the stub label")?
		kinds = [("network", Network), ("timeout", Timeout)]
		(kind, detail, detail_sx, c2) = match c1.src {
			Forms(xs) => {
				whole = List([Sym(c.name, c.pos)].concat(xs), c.pos)
				fields = Scm.keywords(whole, xs.drop_first(c1.at))?
				if fields.len() != 2 {
					return Err(Scm.bad(whole, "stub-http-reject takes exactly :kind and :detail"))
				}
				kind_sx = Scm.required(whole, fields, ":kind")?
				(k, _) = Step.choice({ ..c1, src: Forms([kind_sx]), at: 0 }, "reject kind", kinds)?
				d_sx = Scm.required(whole, fields, ":detail")?
				d = Scm.string(d_sx, ":detail")?
				(k, d, d_sx, { ..c1, at: xs.len() })
			}
			Toks(_) => {
				(k, ca) = Step.choice(c1, "reject kind", kinds)?
				(i, cb) = Step.item(ca, ":detail")?
				d = match i {
					T(t) => t.text
					F(sx) => Scm.string(sx, ":detail")?
				}
				(k, d, Step.sx_of(i), cb)
			}
		}
		if kind == Timeout and detail != "" {
			return Err(Scm.bad(detail_sx, "a timeout has an empty :detail"))
		}
		Ok((StubHttpReject({ label, kind, detail }), c2))
	}

	## `(answer-port N reply "json")`, `(answer-port N throw "message")`,
	## `(answer-port N too-large)`, `(answer-port N timeout)`.
	answer_port : Cur -> Try((Step, Cur), Scm.Problem)
	answer_port = |c| {
		(occurrence, c1) = Step.ordinal(c, "the effect occurrence")?
		(how, c2) = Step.choice(c1, "answer", [("reply", 0.U8), ("throw", 1), ("too-large", 2), ("timeout", 3)])?
		(answer, c3) = match how {
			0 => {
				(j, ca) = Step.text(c2, "the reply JSON")?
				(Reply(j), ca)
			}
			1 => {
				(m, ca) = Step.text(c2, "the thrown message")?
				(Throw(m), ca)
			}
			2 => (TooLarge, c2)
			_ => (Timeout, c2)
		}
		Ok((AnswerPort({ occurrence, answer }), c3))
	}

	## `(answer-js "Pdf.text" ok "json")`, `fail "json"`, `throw "message"`, `hold`, `handle`.
	answer_js : Cur -> Try((Step, Cur), Scm.Problem)
	answer_js = |c| {
		(effect, c1) = Step.name_text(c, "the effect name")?
		(how, c2) = Step.choice(c1, "answer", [("ok", 0.U8), ("fail", 1), ("throw", 2), ("hold", 3), ("handle", 4)])?
		(answer, c3) = match how {
			0 => {
				(j, ca) = Step.text(c2, "the answer JSON")?
				(Reply(j), ca)
			}
			1 => {
				(j, ca) = Step.text(c2, "the failure JSON")?
				(Fail(j), ca)
			}
			2 => {
				(m, ca) = Step.text(c2, "the thrown message")?
				(Throw(m), ca)
			}
			3 => (Hold, c2)
			_ => (Handle, c2)
		}
		Ok((AnswerJs({ name: effect, answer }), c3))
	}

	## `(emit-js "Maps.moves" "json")`, `(emit-js "Maps.moves" end)`, `(emit-js "Maps.moves" fail "json")`.
	emit_js : Cur -> Try((Step, Cur), Scm.Problem)
	emit_js = |c| {
		(effect, c1) = Step.name_text(c, "the effect name")?
		(i, c2) = Step.item(c1, "the value JSON, end or fail")?
		(keyword, value) = match i {
			F(Sym(w, _)) => (w, Err(NoText))
			F(Str(j, _)) => ("", Ok(j))
			F(sx) => return Err(Scm.bad(sx, "the value must be a string, end or fail, got ${Scm.show(sx)}"))
			# A line has no quotes: a word of it that is not `end` or `fail` is the JSON.
			T(t) => if (t.text == "end" or t.text == "fail") (t.text, Err(NoText)) else ("", Ok(t.text))
		}
		match value {
			Ok(j) => Ok((EmitJs({ name: effect, event: Value(j) }), c2))
			Err(NoText) if keyword == "end" => Ok((EmitJs({ name: effect, event: End }), c2))
			Err(NoText) if keyword == "fail" => {
				(j, c3) = Step.text(c2, "the failure JSON")?
				Ok((EmitJs({ name: effect, event: Fail(j) }), c3))
			}
			Err(NoText) => Err(Scm.bad(Step.sx_of(i), "unknown event ${keyword}; expected a JSON string, end or fail"))
		}
	}

	## `(press "CHORD")` at the focus or `(press LOC "CHORD")`; on a line
	## `press focused "CHORD"` or `press LOC "CHORD"`. Then the key options (row KE0), in
	## any order, each once: `:code "CODE"` (the physical key; the key text is then sent
	## exactly as written), `:composing` and `:altgraph`.
	press : Cur -> Try((Step, Cur), Scm.Problem)
	press = |c| {
		(target, c1) = match c.src {
			Forms(xs) =>
				match xs.first() {
					Ok(Str(_, _)) => (Focused, c)
					_ => {
						(l, ca) = Step.loc(c)?
						(At(l), ca)
					}
				}
			Toks(ts) =>
				match ts.get(c.at) {
					Ok(t) if t.text == "focused" => (Focused, { ..c, at: c.at + 1 })
					_ => {
						(l, ca) = Step.loc(c)?
						(At(l), ca)
					}
				}
		}
		(i, c2) = Step.item(c1, "the chord")?
		text0 = match i {
			F(sx) => Scm.string(sx, "the chord")?
			T(t) => t.text
		}
		k = Step.chord(text0, Scm.pos_of(Step.sx_of(i)))?
		var $c = c2
		var $code = ""
		var $composing = Bool.False
		var $altgraph = Bool.False
		var $seen = []
		while Step.has_more($c) {
			(o, co) = Step.item($c, "an option")?
			at = Step.sx_of(o)
			opt = match o {
				F(sx) => Scm.symbol(sx, "an option")?
				T(t) => t.text
			}
			if $seen.contains(opt) {
				return Err(Scm.bad(at, "${opt} is given twice"))
			}
			$seen = $seen.append(opt)
			$c = co
			match opt {
				":code" => {
					needs = Scm.bad(at, "press :code needs a code, such as \"KeyS\"")
					(v, cv) = Step.item($c, ":code") ? |_| needs
					given = match v {
						F(sx) => Scm.string(sx, ":code") ? |_| needs
						T(t) => t.text
					}
					if given == "" or given.starts_with(":") {
						return Err(Scm.bad(if (given == "") Step.sx_of(v) else at, "press :code needs a code, such as \"KeyS\""))
					}
					$code = given
					$c = cv
				}
				":composing" => {
					$composing = Bool.True
				}
				":altgraph" => {
					$altgraph = Bool.True
				}
				_ => return Err(Scm.bad(at, "press takes :code CODE, :composing and :altgraph, got ${opt}"))
			}
		}
		Ok((Press({ target, chord: k, code: $code, composing: $composing, altgraph: $altgraph }), $c))
	}

	## `(until MS CHECK)`: the check is an `expect-` step.
	until : Cur -> Try((Step, Cur), Scm.Problem)
	until = |c| {
		(ms, c1) = Step.uint(c, "the time limit in ms")?
		at = match Step.item(c1, "a check") {
			Ok((i, _)) => Scm.pos_of(Step.sx_of(i))
			Err(_) => c.pos
		}
		(check, c2) = Step.nested(c1)?
		if !Step.is_check(check) {
			return Err({ pos: at, message: "until repeats a check (an expect- step), got ${Step.name(check)}" })
		}
		match check {
			ExpectReact(_) => return Err({ pos: at, message: "until repeats a check; expect-react is a checkpoint, taken once" })
			_ => {}
		}
		Ok((Until({ ms, check }), c2))
	}

	## `(size W H [SCALE])`: the viewport in logical px; the scale is 1 by default.
	size : Cur -> Try((Step, Cur), Scm.Problem)
	size = |c| {
		(width, c1) = Step.uint(c, "the width")?
		(height, c2) = Step.uint(c1, "the height")?
		(scale, c3) = if (Step.has_more(c2)) Step.dec(c2, "the scale")? else (1, c2)
		Ok((Size({ width, height, scale }), c3))
	}

	## `(ime enable)`, `(ime disable)`, `(ime preedit "TEXT" [CURSOR])`, `(ime commit "TEXT")`,
	## `(ime clear-commit "TEXT")`: a cleared preedit and the commit of TEXT in one pass of the
	## host's event loop, as Linux input methods send them.
	ime : Cur -> Try((Step, Cur), Scm.Problem)
	ime = |c| {
		(what, c1) = Step.choice(c, "ime action", [("enable", 0.U8), ("disable", 1), ("preedit", 2), ("commit", 3), ("clear-commit", 4)])?
		match what {
			0 => Ok((Ime(Enable), c1))
			1 => Ok((Ime(Disable), c1))
			2 => {
				(t, c2) = Step.text(c1, "the preedit text")?
				(cursor, c3) = if Step.has_more(c2) {
					(n, ca) = Step.uint(c2, "the cursor")?
					(At(n), ca)
				} else {
					(AtEnd, c2)
				}
				Ok((Ime(Preedit({ text: t, cursor })), c3))
			}
			3 => {
				(t, c2) = Step.text(c1, "the committed text")?
				Ok((Ime(Commit(t)), c2))
			}
			_ => {
				(t, c2) = Step.text(c1, "the committed text")?
				Ok((Ime(ClearCommit(t)), c2))
			}
		}
	}

	## `(delta "MARK" FIELD MIN MAX)`: FIELD grew by MIN to MAX since `(mark "MARK")`.
	delta : Cur -> Try((Step, Cur), Scm.Problem)
	delta = |c| {
		(mark, c1) = Step.name_text(c, "the mark")?
		fields = ["tmpls", "compiles", "probes", "unused", "heap", "calls", "roc"]
		(field, c2) = Step.choice(c1, "delta field", fields.map(|f| (f, f)))?
		(min, c3) = Step.int(c2, "the least growth")?
		(max, c4) = Step.int(c3, "the most growth")?
		if min > max {
			return Err({ pos: c.pos, message: "delta's least growth ${min.to_str()} is over its most ${max.to_str()}" })
		}
		Ok((Delta({ mark, field, min, max }), c4))
	}

	## `(host VERB ARG...)`: a line of the host's own script vocabulary (the
	## old `.txt` verbs of tests/blitz and tests/dvui, docs/BOINK_SPECS.md
	## 6.3), for the checks and actions no other runner shares. A bare word,
	## a string, a number or a boolean is one word of the line; a bare `@K`
	## is the line's pick (`@n`). A verb with a spec step of its own is an
	## error that names that step (`host_typed`).
	host_line : Cur -> Try((Step, Cur), Scm.Problem)
	host_line = |c0| {
		var $c = c0
		var $words = []
		var $nth = match c0.src {
			Toks(_) => c0.nth
			Forms(_) => Unique
		}
		while Step.has_more($c) {
			(i, c1) = Step.item($c, "a word")?
			piece = match i {
				T(t) => t.text
				F(Sym(w, p)) =>
					if w.starts_with("@") and w != "@" {
						k = U64.from_str(w.drop_prefix("@")) ? |_| { pos: p, message: "host: ${w} is not a pick (@K, K a number from 0)" }
						if $nth != Unique {
							return Err({ pos: p, message: "host has a second pick ${w}" })
						}
						$nth = Nth(k)
						""
					} else {
						w
					}
				F(Str(w, _)) => w
				F(Int(n, _)) => n.to_str()
				F(Num(d, _)) => d.to_str()
				F(Bool(b, _)) => if (b) "true" else "false"
				F(other) => return Err(Scm.bad(other, "host takes words, strings and numbers, got ${Scm.show(other)}"))
			}
			# A pick is not a word of the line.
			$words = match i {
				F(Sym(w, _)) if w.starts_with("@") and w != "@" => $words
				_ => $words.append(piece)
			}
			$c = c1
		}
		verb = $words.first() ? |_| { pos: c0.pos, message: "host needs the verb of a host line" }
		match c0.src {
			Forms(xs) =>
				match xs.first() {
					Ok(Sym(_, _)) => {}
					Ok(other) => return Err(Scm.bad(other, "host starts with its verb, a bare word, got ${Scm.show(other)}"))
					Err(_) => {}
				}
			Toks(_) => {}
		}
		match Step.host_typed($words) {
			Ok(typed) => return Err({ pos: c0.pos, message: "host ${verb} has a spec step: write ${typed}" })
			Err(None) => {}
		}
		used = $nth != Unique
		Ok((Host({ words: $words, nth: $nth }), { ..$c, used_nth: $c.used_nth or used }))
	}

	## The spec step of an old script verb, where both drivers that have the
	## verb run that step with its meaning (docs/BOINK_SPECS.md 6.3, the map
	## of SP4's converter). The other verbs stay host lines.
	host_typed : List(Str) -> Try(Str, [None])
	host_typed = |words|
		match words {
			["expect", what, ..] =>
				match what {
					"text" => Ok("(expect-text ...)")
					"value" => Ok("(expect-value ...)")
					"checked" => Ok("(expect-checked ...)")
					"attr" => Ok("(expect-attr ...)")
					"noattr" => Ok("(expect-no-attr ...)")
					"count" => Ok("(expect-count ...)")
					"focus" => Ok("(expect-focused ...)")
					"focused" => Ok("(expect-focused ...)")
					"visible" => Ok("(expect-visible ...)")
					"law" => Ok("(expect-law ...)")
					"calls" => Ok("(expect-calls ...)")
					"blocks" => Ok("(expect-blocks ...)")
					"subs" => Ok("(expect-subs ...)")
					"rect" => Ok("(expect-rect ...)")
					"delta" => Ok("(delta ...)")
					"css" => Ok("(expect-css ...)")
					"animating" => Ok("(expect-animating ...)")
					"animations" => Ok("(expect-animations ...)")
					"keyframes" => Ok("(expect-keyframes ...)")
					"frames" => Ok("(expect-frames ...)")
					"entry" => Ok("(expect-entry ...)")
					# `expect scroll SEL X Y` of an element stays a host line.
					"scroll" if words.get(2) == Ok("viewport") => Ok("(expect-scroll ...)")
					_ => Err(None)
				}
			[verb, ..] =>
				match verb {
					"click" => Ok("(click ...)")
					"key" => Ok("(press ...)")
					"hover" => Ok("(pointer-move ...)")
					"scheme" => Ok("(scheme ...)")
					"dvui" => Ok("(only dvui-walk (host ...))")
					"advance" => Ok("(advance ...)")
					"wait" => Ok("(wait ...)")
					"until" => Ok("(until ...)")
					"size" => Ok("(size ...)")
					"ime" => Ok("(ime ...)")
					"labels" => Ok("(labels ...)")
					"args" => Ok("(setup (args ...))")
					# A bare `(host sim)` starts the simulation after the host lines of its world
					# (`route`, `ws`, `process` ...), as the old task scripts did (SP4e); with a
					# seed it is the setup's.
					"sim" if words.len() > 1 => Ok("(setup (seed N))")
					_ => Err(None)
				}
			[] => Err(None)
		}

	## Every step: its name, its argument count in a form and its grammar.
	forms : List(Form)
	forms = [
		{ name: "click", arity: Any, parse: Step.pointer(|l, o| Click(l, o), [":button", ":mods", ":kind", ":pressure", ":clicks", ":id"]) },
		{ name: "dblclick", arity: Exactly(1), parse: Step.on(|l| DblClick(l)) },
		{ name: "fill", arity: Exactly(2), parse: Step.on_text(|l, t| Fill(l, t), "the text") },
		{ name: "check", arity: Exactly(1), parse: Step.on(|l| Check(l)) },
		{ name: "uncheck", arity: Exactly(1), parse: Step.on(|l| Uncheck(l)) },
		{ name: "select-option", arity: Exactly(2), parse: Step.on_text(|l, t| SelectOption(l, t), "the option") },
		{ name: "press", arity: Between(1, 6), parse: Step.press },
		{ name: "focus", arity: Exactly(1), parse: Step.on(|l| Focus(l)) },
		{ name: "blur", arity: Exactly(1), parse: Step.on(|l| Blur(l)) },
		{ name: "submit", arity: Exactly(1), parse: Step.on(|l| Submit(l)) },
		{
			name: "navigate",
			arity: Exactly(1),
			parse: |c| {
				(s, c1) = Step.location(c)?
				Ok((Navigate(s), c1))
			},
		},
		{ name: "back", arity: Exactly(0), parse: Step.bare(Back) },
		{ name: "forward", arity: Exactly(0), parse: Step.bare(Forward) },
		{ name: "pointer-move", arity: Any, parse: Step.pointer(|l, o| PointerMove(l, o), [":button", ":mods", ":kind", ":pressure", ":id"]) },
		{ name: "pointer-down", arity: Any, parse: Step.pointer(|l, o| PointerDown(l, o), [":button", ":mods", ":kind", ":pressure", ":id"]) },
		{ name: "pointer-up", arity: Any, parse: Step.pointer(|l, o| PointerUp(l, o), [":button", ":mods", ":kind", ":pressure", ":id"]) },
		{ name: "pointer-cancel", arity: Any, parse: Step.pointer(|l, o| PointerCancel(l, o), [":kind", ":id"]) },
		{ name: "context-click", arity: Any, parse: Step.pointer(|l, o| ContextClick(l, o), [":mods", ":kind", ":pressure", ":id"]) },
		{ name: "long-press", arity: Any, parse: Step.long_press },
		{ name: "expect-text", arity: Exactly(2), parse: Step.on_text(|l, t| ExpectText(l, t), "the text") },
		{ name: "expect-value", arity: Exactly(2), parse: Step.on_text(|l, t| ExpectValue(l, t), "the value") },
		{ name: "expect-visible", arity: Exactly(1), parse: Step.on(|l| ExpectVisible(l)) },
		{ name: "expect-absent", arity: Exactly(1), parse: Step.on(|l| ExpectAbsent(l)) },
		{
			name: "expect-attr",
			arity: Exactly(3),
			parse: |c| {
				(target, c1) = Step.loc(c)?
				(n, c2) = Step.attr_name(c1)?
				(value, c3) = Step.text(c2, "the attribute value")?
				Ok((ExpectAttr({ target, name: n, value }), c3))
			},
		},
		{
			name: "expect-no-attr",
			arity: Exactly(2),
			parse: |c| {
				(target, c1) = Step.loc(c)?
				(n, c2) = Step.attr_name(c1)?
				Ok((ExpectNoAttr({ target, name: n }), c2))
			},
		},
		{ name: "expect-checked", arity: Exactly(2), parse: Step.on_bool(|l, b| ExpectChecked(l, b)) },
		{ name: "expect-disabled", arity: Exactly(2), parse: Step.on_bool(|l, b| ExpectDisabled(l, b)) },
		{ name: "expect-focused", arity: Exactly(1), parse: Step.on(|l| ExpectFocused(l)) },
		{ name: "expect-current-location", arity: Exactly(1), parse: Step.one_text(|t| ExpectLocation(t), "the location") },
		{ name: "expect-document-title", arity: Exactly(1), parse: Step.one_text(|t| ExpectTitle(t), "the title") },
		{ name: "close-window", arity: Exactly(0), parse: Step.bare(CloseWindow) },
		{ name: "expect-held", arity: Exactly(1), parse: Step.one_text(|t| ExpectHeld(t), "the outcome of the last close-window, close or none") },
		{
			name: "expect-count",
			arity: Exactly(2),
			parse: |c| {
				(l, c1) = Step.loc(c)?
				(n, c2) = Step.uint(c1, "the count")?
				Ok((ExpectCount(l, n), c2))
			},
		},
		{ name: "stub-http", arity: Any, parse: Step.stub_http },
		{ name: "stub-http-reject", arity: Any, parse: Step.stub_reject },
		{
			name: "run-effect",
			arity: Exactly(1),
			parse: |c| {
				(n, c1) = Step.ordinal(c, "the effect occurrence")?
				Ok((RunEffect(n), c1))
			},
		},
		{ name: "expect-pending-effects", arity: Exactly(1), parse: Step.count(|n| ExpectPendingEffects(n), "the pending count") },
		{ name: "expect-request", arity: Any, parse: Step.expect_request },
		{
			name: "tick-interval",
			arity: Exactly(1),
			parse: |c| {
				(n, c1) = Step.period(c)?
				Ok((TickInterval(n), c1))
			},
		},
		{
			name: "emit-port",
			arity: Exactly(2),
			parse: |c| {
				(port, c1) = Step.name_text(c, "the port name")?
				(json, c2) = Step.text(c1, "the message JSON")?
				Ok((EmitPort({ port, json }), c2))
			},
		},
		{ name: "answer-port", arity: Between(2, 3), parse: Step.answer_port },
		{
			name: "expect-port-sent",
			arity: Exactly(3),
			parse: |c| {
				(port, c1) = Step.name_text(c, "the port name")?
				(index, c2) = Step.ordinal(c1, "the command's place")?
				(json, c3) = Step.text(c2, "the message JSON")?
				Ok((ExpectPortSent({ port, index, json }), c3))
			},
		},
		{ name: "answer-js", arity: Between(2, 3), parse: Step.answer_js },
		{ name: "emit-js", arity: Between(2, 3), parse: Step.emit_js },
		{
			name: "expect-js-call",
			arity: Exactly(3),
			parse: |c| {
				(effect, c1) = Step.name_text(c, "the effect name")?
				(index, c2) = Step.ordinal(c1, "the call's place")?
				(json, c3) = Step.text(c2, "the input JSON")?
				Ok((ExpectJsCall({ name: effect, index, json }), c3))
			},
		},
		{
			name: "expect-js-listening",
			arity: Exactly(2),
			parse: |c| {
				(effect, c1) = Step.name_text(c, "the effect name")?
				(streams, c2) = Step.uint(c1, "the stream count")?
				Ok((ExpectJsListening({ name: effect, count: streams }), c2))
			},
		},
		{
			name: "emit-component",
			arity: Exactly(3),
			parse: |c| {
				(component, c1) = Step.name_text(c, "the component name")?
				(value_name, c2) = Step.name_text(c1, "the value's name")?
				(json, c3) = Step.text(c2, "the value JSON")?
				Ok((EmitComponent({ component, name: value_name, json }), c3))
			},
		},
		{ name: "expect-law", arity: Exactly(0), parse: Step.bare(ExpectLaw) },
		{ name: "expect-react", arity: Any, parse: Step.react },
		{ name: "expect-promise", arity: Exactly(1), parse: |c| Step.name_text(c, "the line").map_ok(|(t, c1)| (ExpectPromise(t), c1)) },
		{ name: "expect-law-fail", arity: Exactly(1), parse: |c| Step.name_text(c, "the failure").map_ok(|(t, c1)| (ExpectLawFail(t), c1)) },
		{ name: "expect-calls", arity: Exactly(1), parse: Step.count(|n| ExpectCalls(n), "the call count") },
		{ name: "expect-writes", arity: Exactly(1), parse: Step.count(|n| ExpectWrites(n), "the write count") },
		{
			name: "expect-allocs",
			arity: Exactly(1),
			parse: |c| {
				(s, c1) = Step.name_text(c, "the scenario")?
				Ok((ExpectAllocs(s), c1))
			},
		},
		{ name: "expect-blocks", arity: Exactly(1), parse: Step.count(|n| ExpectBlocks(n), "the block count") },
		{ name: "expect-subs", arity: Exactly(1), parse: Step.count(|n| ExpectSubs(n), "the subscription count") },
		{
			name: "expect-tasks",
			arity: Any,
			parse: |c| {
				(ks, c1) = Step.texts(c, "a task key")?
				Ok((ExpectTasks(ks), c1))
			},
		},
		{ name: "expect-no-task-errors", arity: Exactly(0), parse: Step.bare(ExpectNoTaskErrors) },
		{ name: "expect-task-error", arity: Exactly(1), parse: Step.one_text(|t| ExpectTaskError(t), "the failure text") },
		{
			name: "mark-node",
			arity: Exactly(2),
			parse: |c| {
				(l, c1) = Step.loc(c)?
				(n, c2) = Step.name_text(c1, "the node name")?
				Ok((MarkNode(l, n), c2))
			},
		},
		{
			name: "expect-same-node",
			arity: Exactly(2),
			parse: |c| {
				(l, c1) = Step.loc(c)?
				(n, c2) = Step.name_text(c1, "the node name")?
				Ok((ExpectSameNode(l, n), c2))
			},
		},
		{ name: "advance", arity: Exactly(1), parse: Step.count(|n| Advance(n), "the time in ms") },
		{ name: "wait", arity: Exactly(1), parse: Step.count(|n| Wait(n), "the time in ms") },
		{ name: "dev-save", arity: Exactly(0), parse: Step.bare(DevSave) },
		{ name: "dev-error", arity: Exactly(1), parse: Step.one_text(|t| DevError(t), "the error text") },
		{ name: "until", arity: Exactly(2), parse: Step.until },
		{ name: "size", arity: Between(2, 3), parse: Step.size },
		{
			name: "scheme",
			arity: Exactly(1),
			parse: |c| {
				(s, c1) = Step.choice(c, "scheme", [("light", Light), ("dark", Dark)])?
				Ok((Scheme(s), c1))
			},
		},
		{
			name: "motion",
			arity: Exactly(1),
			parse: |c| {
				(m, c1) = Step.choice(c, "motion preference", [("reduce", Reduce), ("no-preference", NoPreference)])?
				Ok((Motion(m), c1))
			},
		},
		{ name: "ime", arity: Between(1, 3), parse: Step.ime },
		{
			name: "wheel",
			arity: Any,
			parse: |c| {
				(l, c1) = Step.loc(c)?
				(dy, c2) = Step.int(c1, "the wheel delta")?
				(o, c3) = Step.ptr_opts(c2, [":mods", ":zoom"])?
				Ok((Wheel(l, dy, o), c3))
			},
		},
		{
			name: "drag",
			arity: Exactly(5),
			parse: |c| {
				(target, c1) = Step.loc(c)?
				(from_x, c2) = Step.dec(c1, "the start x fraction")?
				(from_y, c3) = Step.dec(c2, "the start y fraction")?
				(to_x, c4) = Step.dec(c3, "the end x fraction")?
				(to_y, c5) = Step.dec(c4, "the end y fraction")?
				Ok((Drag({ target, from_x, from_y, to_x, to_y }), c5))
			},
		},
		{
			name: "expect-rect",
			arity: Exactly(5),
			parse: |c| {
				(target, c1) = Step.loc(c)?
				(x, c2) = Step.dec(c1, "x")?
				(y, c3) = Step.dec(c2, "y")?
				(width, c4) = Step.dec(c3, "the width")?
				(height, c5) = Step.dec(c4, "the height")?
				Ok((ExpectRect({ target, x, y, width, height }), c5))
			},
		},
		{
			name: "screenshot",
			arity: Exactly(1),
			parse: |c| {
				(p, c1) = Step.name_text(c, "the path")?
				Ok((Screenshot(p), c1))
			},
		},
		{
			name: "mark",
			arity: Exactly(1),
			parse: |c| {
				(m, c1) = Step.name_text(c, "the mark")?
				Ok((Mark(m), c1))
			},
		},
		{ name: "delta", arity: Exactly(4), parse: Step.delta },
		{
			name: "bench",
			arity: Exactly(4),
			parse: |c| {
				(_, c1) = Step.choice(c, "bench", [("wheel", {})])?
				(target, c2) = Step.loc(c1)?
				(dy, c3) = Step.int(c2, "the wheel delta")?
				(frames, c4) = Step.uint(c3, "the frame count")?
				Ok((BenchWheel({ target, dy, frames }), c4))
			},
		},
		{ name: "labels", arity: Exactly(0), parse: Step.bare(Labels) },
		{
			name: "slide",
			arity: Exactly(2),
			parse: |c| {
				(l, c1) = Step.loc(c)?
				(v, c2) = Step.dec(c1, "the slider value")?
				Ok((Slide(l, v), c2))
			},
		},
		{ name: "dump", arity: Exactly(0), parse: Step.bare(Dump) },
		{
			name: "scroll",
			arity: Exactly(3),
			parse: |c| {
				(target, c1) = Step.loc(c)?
				(first, c2) = Step.uint(c1, "the first row in sight")?
				(shown, c3) = Step.uint(c2, "the number of rows in sight")?
				Ok((Scroll({ target, first, count: shown }), c3))
			},
		},
		{
			name: "expect-range",
			arity: Exactly(4),
			parse: |c| {
				(target, c1) = Step.loc(c)?
				(start, c2) = Step.uint(c1, "the first row in view")?
				(end, c3) = Step.uint(c2, "the end of the rows in view")?
				(len, c4) = Step.uint(c3, "the length of the list")?
				Ok((ExpectRange({ target, start, end, len }), c4))
			},
		},
		{
			name: "expect-rows",
			arity: Exactly(2),
			parse: |c| {
				(l, c1) = Step.loc(c)?
				(k, c2) = Step.uint(c1, "the number of rows")?
				Ok((ExpectRows(l, k), c2))
			},
		},
		{
			name: "expect-views",
			arity: Exactly(3),
			parse: |c| {
				(target, c1) = Step.loc(c)?
				(min, c2) = Step.uint(c1, "the fewest views")?
				(max, c3) = Step.uint(c2, "the most views")?
				Ok((ExpectViews({ target, min, max }), c3))
			},
		},
		{
			name: "expect-appkit",
			arity: Exactly(3),
			parse: |c| {
				(which, c1) = Step.choice(c, "AppKit counter", Step.appkit_counters.map(|n| (n, n)))?
				(min, c2) = Step.uint(c1, "the fewest")?
				(max, c3) = Step.uint(c2, "the most")?
				Ok((ExpectAppKit({ counter: which, min, max }), c3))
			},
		},
		{
			name: "expect-anim",
			arity: Exactly(2),
			parse: |c| {
				(l, c1) = Step.loc(c)?
				(i, c2) = Step.item(c1, "the values")?
				v = match i {
					F(sx) => Scm.string(sx, "the values")?
					T(t) => t.text
				}
				_ = Step.anim_values(v) ? |why| Scm.bad(Step.sx_of(i), why)
				Ok((ExpectAnim(l, v), c2))
			},
		},
		{ name: "expect-leaving", arity: Exactly(1), parse: Step.count(|n| ExpectLeaving(n), "the leaving block count") },
		# Drawing surfaces (macOS step M19): the controlled frame clock, the synthetic sources,
		# and a surface's last frame.
		{ name: "frame", arity: Exactly(1), parse: Step.count(|n| Frame(n), "the time in ms") },
		{
			name: "step-source",
			arity: Exactly(2),
			parse: |c| {
				(source, c1) = Step.name_text(c, "the source name")?
				(steps, c2) = Step.uint(c1, "the steps")?
				Ok((StepSource({ source, count: steps }), c2))
			},
		},
		{
			name: "expect-surfaces",
			arity: Exactly(3),
			parse: |c| {
				(shown, c1) = Step.uint(c, "the surfaces shown")?
				(ticking, c2) = Step.uint(c1, "the surfaces on the frame clock")?
				(time, c3) = Step.uint(c2, "the frame clock's time in ms")?
				Ok((ExpectSurfaces({ shown, ticking, time }), c3))
			},
		},
		{
			name: "expect-scene",
			arity: Exactly(2),
			parse: |c| {
				(l, c1) = Step.loc(c)?
				(i, c2) = Step.item(c1, "the scene")?
				v = match i {
					F(sx) => Scm.string(sx, "the scene")?
					T(t) => t.text
				}
				Ok((ExpectScene(l, v), c2))
			},
		},
		# Menus (macOS step MS-M2): a choice by a path of titles, and a menu-bar item's state.
		{ name: "menu", arity: Between(2, 16), parse: |c| Step.menu_path(c, 2).map_ok(|(path, c1)| (Menu(path), c1)) },
		{
			name: "context-menu",
			arity: Between(2, 16),
			parse: |c| {
				(l, c1) = Step.loc(c)?
				(path, c2) = Step.menu_path(c1, 1)?
				Ok((ContextMenu(l, path), c2))
			},
		},
		{
			name: "menu-button",
			arity: Between(2, 16),
			parse: |c| {
				(l, c1) = Step.loc(c)?
				(path, c2) = Step.menu_path(c1, 1)?
				Ok((MenuButton(l, path), c2))
			},
		},
		{
			name: "expect-menu-item",
			arity: Between(3, 16),
			parse: |c| {
				(state, c1) = Step.choice(c, "menu item state", ["enabled", "disabled", "checked", "unchecked"].map(|w| (w, w)))?
				(path, c2) = Step.menu_path(c1, 2)?
				Ok((ExpectMenuItem({ state, path }), c2))
			},
		},
		{ name: "status-item", arity: Between(1, 16), parse: |c| Step.menu_path(c, 1).map_ok(|(path, c1)| (StatusItem(path), c1)) },
		# The quit (macOS step MS-L1): Mod+Q, the answer of the Discard sheet, the quit's state.
		{ name: "quit", arity: Exactly(0), parse: Step.bare(Quit) },
		{ name: "answer-question", arity: Exactly(1), parse: Step.one_text(|t| AnswerQuestion(t), "the title of a button of the question, Discard or Cancel") },
		{
			name: "expect-quit",
			arity: Exactly(1),
			parse: |c| Step.choice(c, "quit state", ["none", "waiting", "canceled", "done"].map(|w| (w, w))).map_ok(|(w, c1)| (ExpectQuit(w), c1)),
		},
		# Keep running (macOS step MS-H1): a click on the Dock icon, the app still runs.
		{ name: "reopen", arity: Exactly(0), parse: Step.bare(Reopen) },
		{ name: "expect-running", arity: Exactly(0), parse: Step.bare(ExpectRunning) },
		# Workers (macOS step M18, upstream's steps): the pool size, the wait for every job
		# in flight, and the pool's counts.
		{
			name: "worker-pool",
			arity: Exactly(1),
			parse: |c| {
				(n, c1) = Step.uint(c, "the worker count")?
				if n == 0 or n > 64 {
					return Err({ pos: c.pos, message: "the worker count must be 1 to 64" })
				}
				Ok((WorkerPool(n), c1))
			},
		},
		{ name: "await-work", arity: Exactly(0), parse: Step.bare(AwaitWork) },
		{ name: "expect-workers", arity: Any, parse: Step.expect_workers },
		# Storage and picked files (M11, M13): the files of the setup, by name, picked at a
		# file input or file button, or dropped on a drop zone; a fresh start with the same
		# store; the store and the saves now.
		{ name: "files", arity: Between(2, 65), parse: Step.picks(|target, names| Files({ target, names })) },
		{ name: "drop", arity: Between(2, 65), parse: Step.picks(|target, names| Drop({ target, names })) },
		{ name: "reload", arity: Exactly(0), parse: Step.bare(Reload) },
		{
			name: "expect-storage",
			arity: Exactly(2),
			parse: |c| {
				(k, c1) = Step.text(c, "the key")?
				(v, c2) = Step.text(c1, "the value")?
				Ok((ExpectStorage(k, v), c2))
			},
		},
		{
			name: "expect-no-storage",
			arity: Exactly(1),
			parse: |c| {
				(k, c1) = Step.text(c, "the key")?
				Ok((ExpectNoStorage(k), c1))
			},
		},
		# Another tab or window changed a key of the local area (`View.persist`'s `storage`
		# subscription): `(storage-changed KEY VALUE)` sets the key (VALUE as the store holds it:
		# the text, or the base64 of a bytes value) and fires the subscription, `(storage-changed
		# KEY)` removes it. The change comes from outside: the app's own writes fire nothing.
		{
			name: "storage-changed",
			arity: Between(1, 2),
			parse: |c| {
				(k, c1) = Step.text(c, "the key")?
				if Step.has_more(c1) {
					(v, c2) = Step.text(c1, "the value")?
					Ok((StorageChanged({ key: k, value: Ok(v) }), c2))
				} else {
					Ok((StorageChanged({ key: k, value: Err(Removed) }), c1))
				}
			},
		},
		{
			name: "expect-saved",
			arity: Exactly(2),
			parse: |c| {
				(n, c1) = Step.text(c, "the file name")?
				(t, c2) = Step.text(c1, "the contents")?
				Ok((ExpectSaved(n, t), c2))
			},
		},
		{
			name: "expect-css",
			arity: Exactly(3),
			parse: |c| {
				(target, c1) = Step.loc(c)?
				(prop, c2) = Step.bare_name(c1, "the CSS property")?
				(value, c3) = Step.text(c2, "the computed value")?
				Ok((ExpectCss({ target, prop, value }), c3))
			},
		},
		{
			name: "expect-animating",
			arity: Exactly(1),
			parse: |c| {
				(b, c1) = Step.boolean(c, "the expected value")?
				Ok((ExpectAnimating(b), c1))
			},
		},
		{
			name: "expect-animations",
			arity: Between(2, 3),
			parse: |c| {
				(target, c1) = Step.loc(c)?
				(k, c2) = Step.uint(c1, "the animation count")?
				(subtree, c3) = if (Step.has_more(c2)) Step.choice(c2, "word", [("subtree", Bool.True)])? else (Bool.False, c2)
				Ok((ExpectAnimations({ target, count: k, subtree }), c3))
			},
		},
		{ name: "expect-keyframes", arity: Exactly(1), parse: Step.count(|n| ExpectKeyframes(n), "the spec count") },
		{ name: "expect-frames", arity: Exactly(1), parse: Step.count(|n| ExpectFrames(n), "the frame count") },
		{
			name: "expect-scroll",
			arity: Exactly(2),
			parse: |c| {
				(x, c1) = Step.dec(c, "x")?
				(y, c2) = Step.dec(c1, "y")?
				Ok((ExpectScroll({ x, y }), c2))
			},
		},
		{ name: "expect-entry", arity: Exactly(2), parse: Step.on_text(|l, t| ExpectEntry(l, t), "the entry") },
		{
			name: "dispatch",
			arity: Exactly(3),
			parse: |c| {
				(target, c1) = Step.loc(c)?
				(event, c2) = Step.bare_name(c1, "the event")?
				(data, c3) = Step.text(c2, "the data")?
				Ok((Dispatch({ target, event, data }), c3))
			},
		},
		{ name: "host-answer", arity: Between(2, 5), parse: Step.host_answer },
		{
			name: "host-event",
			arity: Exactly(2),
			parse: |c| {
				(n, c1) = Step.text(c, "the event's name")?
				(data, c2) = Step.text(c1, "the event's data")?
				if n == "" {
					return Err({ pos: c.pos, message: "host-event needs an event name" })
				}
				Ok((HostEvent({ name: n, data }), c2))
			},
		},
		{
			name: "expect-host",
			arity: Between(0, 1),
			parse: |c|
				if Step.has_more(c) {
					(request, c1) = Step.text(c, "the request")?
					Ok((ExpectHost(Line(request)), c1))
				} else {
					Ok((ExpectHost(Nothing), c))
				},
		},
		{
			name: "expect-status",
			arity: Exactly(2),
			parse: |c| {
				(u, c1) = Step.url_arg(c)?
				(i, c2) = Step.item(c1, "the status")?
				status = Scm.unsigned(Step.sx_of(i), "the status")?
				if status < 100 or status > 999 {
					return Err(Scm.bad(Step.sx_of(i), "an HTTP status is 100 to 999"))
				}
				Ok((ExpectStatus({ url: u, status }), c2))
			},
		},
		{
			name: "expect-header",
			arity: Exactly(3),
			parse: |c| {
				(u, c1) = Step.url_arg(c)?
				(n, c2) = Step.bare_name(c1, "the header name")?
				(value, c3) = Step.text(c2, "the header value")?
				Ok((ExpectHeader({ url: u, name: n, value }), c3))
			},
		},
		{ name: "expect-body-has", arity: Exactly(2), parse: Step.on_url(|r| ExpectBodyHas(r)) },
		{ name: "expect-body-lacks", arity: Exactly(2), parse: Step.on_url(|r| ExpectBodyLacks(r)) },
		{ name: "expect-hydrated", arity: Exactly(0), parse: Step.bare(ExpectHydrated) },
		{ name: "expect-adopted", arity: Exactly(0), parse: Step.bare(ExpectAdopted) },
		{ name: "host", arity: Between(1, 64), parse: Step.host_line },
	]

	## `(host-answer "NAME" "TEXT" [:status N] [:hold])`: the status is 200 unless given;
	## a held answer has the text "".
	host_answer : Cur -> Try((Step, Cur), Scm.Problem)
	host_answer = |c| {
		(n, c1) = Step.text(c, "the service's name")?
		(answer_text, c2) = Step.text(c1, "the answer's text")?
		if n == "" {
			return Err({ pos: c.pos, message: "host-answer needs a service name" })
		}
		var $c = c2
		var $status = 200.U64
		var $hold = Bool.False
		var $seen = []
		while Step.has_more($c) {
			(o, co) = Step.item($c, "an option")?
			at = Step.sx_of(o)
			opt = match o {
				F(sx) => Scm.symbol(sx, "an option")?
				T(t) => t.text
			}
			if $seen.contains(opt) {
				return Err(Scm.bad(at, "${opt} is given twice"))
			}
			$seen = $seen.append(opt)
			$c = co
			match opt {
				":status" => {
					(status, cs) = Step.uint($c, "the status")?
					if status > 65535 {
						return Err(Scm.bad(at, "a status is 0 to 65535"))
					}
					$status = status
					$c = cs
				}
				":hold" => {
					$hold = Bool.True
				}
				_ => return Err(Scm.bad(at, "host-answer takes :status N and :hold, got ${opt}"))
			}
		}
		if $hold and (answer_text != "" or $status != 200) {
			return Err({ pos: c.pos, message: "a held answer has no status and the text \"\"" })
		}
		Ok((HostAnswer({ name: n, status: $status, text: answer_text, hold: $hold }), $c))
	}

	## `(folder NAME (PATH TEXT)...)`; on a step line `folder "NAME" "PATH" "TEXT" ...`.
	folder_form : Cur -> Try((Setup, Cur), Scm.Problem)
	folder_form = |c| {
		(n, c1) = Step.name_text(c, "the folder's name")?
		if n == "" or n.contains("/") or n == "." or n == ".." {
			return Err({ pos: c.pos, message: "a folder name must be a non-empty name without a directory" })
		}
		var $files = []
		var $c = c1
		while Step.has_more($c) {
			(path, contents, cn) = match $c.src {
				Forms(xs) =>
					match Scm.arg(xs, $c.at) {
						List([Str(p, _), Str(t, _)], _) => (p, t, { ..$c, at: $c.at + 1 })
						other => return Err(Scm.bad(other, "a file of a folder is (\"PATH\" \"TEXT\"), got ${Scm.show(other)}"))
					}
				Toks(_) => {
					(p, ca) = Step.text($c, "a path")?
					(t, cb) = Step.text(ca, "the contents of ${p}")?
					(p, t, cb)
				}
			}
			if path.split_on("/").any(|part| part == "" or part == "." or part == "..") {
				return Err({ pos: c.pos, message: "a path in a folder is relative, with no \".\" or \"..\" part: \"${path}\"" })
			}
			$files = $files.append({ path, text: contents })
			$c = cn
		}
		Ok((Folder({ name: n, files: $files }), $c))
	}

	## `(files LOC NAME...)`, `(drop LOC NAME...)`: a locator and at least one file name.
	picks : (Loc, List(Str) -> Step) -> (Cur -> Try((Step, Cur), Scm.Problem))
	picks = |make| |c| {
		(target, c1) = Step.loc(c)?
		var $names = []
		var $c = c1
		while Step.has_more($c) {
			(n, cn) = Step.text($c, "a file name")?
			$names = $names.append(n)
			$c = cn
		}
		if $names.is_empty() {
			return Err({ pos: c.pos, message: "${c.name} names at least one file of the setup" })
		}
		Ok((make(target, $names), $c))
	}

	## The titles of a menu path, each not empty: the menus, then the item; at least `min`.
	menu_path : Cur, U64 -> Try((List(Str), Cur), Scm.Problem)
	menu_path = |c, min| {
		var $path = []
		var $c = c
		while Step.has_more($c) {
			(t, ct) = Step.name_text($c, "a menu title")?
			$path = $path.append(t)
			$c = ct
		}
		if $path.len() < min {
			wanted = if (min == 1) "the item" else "a menu and its item"
			return Err({ pos: c.pos, message: "${c.name} names ${wanted}" })
		}
		Ok(($path, $c))
	}

	## The counts of `expect-workers` (upstream's names).
	worker_counts : List(Str)
	worker_counts = ["limit", "live", "running", "queued", "started", "answered", "lost", "stopped", "timed-out", "dropped"]

	## `(expect-workers :running 1 :queued 7 ...)`, each count once, at least one; on a line
	## `expect-workers "running" 1 "queued" 7 ...`.
	expect_workers : Cur -> Try((Step, Cur), Scm.Problem)
	expect_workers = |c| {
		known = |count_name, sx|
			if Step.worker_counts.contains(count_name) {
				Ok({})
			} else {
				Err(Scm.bad(sx, "unknown worker count ${count_name}; expected ${Str.join_with(Step.worker_counts, ", ")}"))
			}
		var $out = []
		var $c = c
		match c.src {
			Forms(xs) => {
				whole = List([Sym(c.name, c.pos)].concat(xs), c.pos)
				fields = Scm.keywords(whole, xs.drop_first(c.at))?
				for f in fields {
					key = f.key.drop_prefix(":")
					known(key, f.value)?
					if $out.any(|w| w.name == key) {
						return Err(Scm.bad(f.value, "${f.key} is given twice"))
					}
					$out = $out.append({ name: key, count: Scm.unsigned(f.value, f.key)? })
				}
				$c = { ..c, at: xs.len() }
			}
			Toks(_) => {
				while Step.has_more($c) {
					(key, ca) = Step.text($c, "a worker count name")?
					(k, cb) = Step.uint(ca, "the count of ${key}")?
					$out = $out.append({ name: key, count: k })
					$c = cb
				}
			}
		}
		if $out.is_empty() {
			return Err({ pos: c.pos, message: "expect-workers names at least one count" })
		}
		Ok((ExpectWorkers($out), $c))
	}

	## The counters of `expect-appkit` (step M17), counted from the start of the last action:
	## `makeView` (views made), `constraints` (Auto Layout constraints activated),
	## `insertRows`, `removeRows`, `moveRow` (the table's row updates), `reload` (its
	## `reloadData` calls), `stringValue` (text sets on a view), `insertAnimated` and `removeAnimated` (the table's row inserts and removals that animate: a row with an intro or an outro that a model write inserts or removes), `rowsChanged` (`noteNumberOfRowsChanged`), and the diagnostics of a windowed list's animated change: `fadeInMarked` (rows marked by an INTRO record), `finishWindowed`, `animatedChangeNone` (no animated change) with its reason `noneDelta`, `noneMarks` or `noneFadedOut`, the effect of each animated insert and removal (`insertFade`, `insertSlideUp`, `insertSlideDown`, `insertSlideLeft`, `insertSlideRight`, `insertGap` and the same six `remove` names, the table row kinds `row_fade`, `row_slide` and `row_gap`), the swaps of a container by the `CATransition` type they play (`transitionFade`, `transitionPush`, `transitionMoveIn`, `transitionReveal`; `transition:swap`), the `CATransition` subtype each played (`transitionFromLeft`, `transitionFromRight`, `transitionFromTop`, `transitionFromBottom`), and the swaps whose container layer is geometry-flipped (`swapLayerFlipped`) and whose view is flipped (`swapViewFlipped`, Mac only), the disclosures of stack children (`discloseShow` and `discloseHide`, `in:disclose` and `out:disclose`) and those whose animated layout moved a neighbour (`discloseNeighbours`), the layer plays with a spring timing (`springPlay`, a `CASpringAnimation`), the starts of a `play:` loop (`playStart`) and, on both hosts, `ops`
	## (the batch's tree-writing records) and `handler` (HANDLER records). The Linux test
	## host has no AppKit: it counts `ops`, `handler` and the table's counters (`insertRows` to
	## `removeGap`) from a model of Lists.swift, the swaps and the disclosures from a model of Anim.swift, and passes `makeView`, `constraints`, `stringValue` and `swapViewFlipped`.
	appkit_counters : List(Str)
	appkit_counters = ["makeView", "constraints", "insertRows", "removeRows", "moveRow", "reload", "stringValue", "insertAnimated", "removeAnimated", "rowsChanged", "fadeInMarked", "finishWindowed", "animatedChangeNone", "noneDelta", "noneMarks", "noneFadedOut", "insertFade", "insertSlideUp", "insertSlideDown", "insertSlideLeft", "insertSlideRight", "insertGap", "removeFade", "removeSlideUp", "removeSlideDown", "removeSlideLeft", "removeSlideRight", "removeGap", "transitionFade", "transitionPush", "transitionMoveIn", "transitionReveal", "transitionFromLeft", "transitionFromRight", "transitionFromTop", "transitionFromBottom", "swapLayerFlipped", "swapViewFlipped", "discloseShow", "discloseHide", "discloseNeighbours", "springPlay", "playStart", "ops", "handler"]

	## The values of `expect-anim`: `NAME=NUMBER` words, one space apart, each name once, the
	## names the frame fields of the macOS animation wire (`MacAnim.Frame`) and the signed
	## layer geometry the Mac runner alone has (`m12`, `m21`, `fx`, `fy`, docs/BOINK_SPECS.md 6.13).
	anim_values : Str -> Try({}, Str)
	anim_values = |v| {
		names = ["opacity", "dx", "dy", "mx", "my", "sx", "sy", "rotate", "m12", "m21", "fx", "fy"]
		var $seen = []
		if v == "" {
			return Err("expect-anim needs at least one NAME=NUMBER value")
		}
		for w in v.split_on(" ") {
			match w.split_on("=") {
				[n, num] => {
					if !names.contains(n) {
						return Err("unknown animated value ${n}; expected ${Step.or_list(names)}")
					}
					if $seen.contains(n) {
						return Err("expect-anim names ${n} twice")
					}
					match Dec.from_str(num) {
						Ok(_) => {}
						Err(_) => return Err("the value of ${n} is not a number: ${num}")
					}
					$seen = $seen.append(n)
				}
				_ => return Err("an expect-anim value is NAME=NUMBER, got \"${w}\"")
			}
		}
		Ok({})
	}

	## An attribute name: a bare word or a string in a form.
	attr_name : Cur -> Try((Str, Cur), Scm.Problem)
	attr_name = |c| Step.bare_name(c, "the attribute name")

	## A name that is a bare word or a string in a form (an attribute, a CSS
	## property), not empty.
	bare_name : Cur, Str -> Try((Str, Cur), Scm.Problem)
	bare_name = |c, what| {
		(i, c1) = Step.item(c, what)?
		n = match i {
			F(Sym(s, _)) => s
			F(Str(s, _)) => s
			F(sx) => return Err(Scm.bad(sx, "${what} is a bare word or a string"))
			T(t) => t.text
		}
		if n == "" {
			return Err(Scm.bad(Step.sx_of(i), "${what} must not be empty"))
		}
		Ok((n, c1))
	}

	# ------------------------------------------------------------- the setup

	SetupForm : { name : Str, arity : Arity, parse : Cur -> Try((Setup, Cur), Scm.Problem) }

	setup_forms : List(SetupForm)
	setup_forms = [
		{
			name: "app",
			arity: Between(1, 2),
			parse: |c| {
				(path, c1) = Step.name_text(c, "the app's path")?
				(view, c2) = if (Step.has_more(c1)) Step.choice(c1, "view", [("html", Html), ("dvui", Dvui), ("macos", Macos), ("android", Android)])? else (Html, c1)
				Ok((App({ path, view }), c2))
			},
		},
		{
			name: "args",
			arity: Exactly(1),
			parse: |c| {
				(a, c1) = Step.text(c, "the arguments")?
				Ok((Args(a), c1))
			},
		},
		{
			name: "seed",
			arity: Exactly(1),
			parse: |c| {
				(n, c1) = Step.uint(c, "the seed")?
				Ok((Seed(n), c1))
			},
		},
		{
			name: "initial-location",
			arity: Exactly(1),
			parse: |c| {
				(s, c1) = Step.location(c)?
				Ok((InitialLocation(s), c1))
			},
		},
		{
			name: "file",
			arity: Exactly(3),
			parse: |c| {
				(i, c1) = Step.item(c, "the file name")?
				n = match i {
					F(sx) => Scm.string(sx, "the file name")?
					T(t) => t.text
				}
				if n == "" or n.contains("/") or n == "." or n == ".." {
					return Err(Scm.bad(Step.sx_of(i), "a file name must be a non-empty name without a directory"))
				}
				(mime, c2) = Step.name_text(c1, "the media type")?
				(t, c3) = Step.text(c2, "the contents")?
				Ok((File({ name: n, mime, text: t }), c3))
			},
		},
		{ name: "folder", arity: Between(1, 129), parse: Step.folder_form },
		{ name: "local-storage", arity: Exactly(2), parse: Step.storage_item(Local) },
		{ name: "session-storage", arity: Exactly(2), parse: Step.storage_item(Session) },
		{
			name: "page",
			arity: Exactly(1),
			parse: |c| {
				(s, c1) = Step.location(c)?
				Ok((Page(s), c1))
			},
		},
		{ name: "hosts", arity: Between(1, 5), parse: Step.hosts_setup },
		{ name: "bare", arity: Exactly(0), parse: |c| Ok((Bare, c)) },
	]

	## `(local-storage KEY VALUE)`, `(session-storage KEY VALUE)`: a seeded store entry.
	storage_item : [Local, Session] -> (Cur -> Try((Setup, Cur), Scm.Problem))
	storage_item = |area| |c| {
		(key, c1) = Step.text(c, "the key")?
		(value, c2) = Step.text(c1, "the value")?
		Ok((Storage({ area, key, value }), c2))
	}

	is_setup_name : Str -> Bool
	is_setup_name = |n| Step.setup_forms.any(|f| f.name == n)

	## One setup item from a `.scm` form.
	setup_form : Scm.Sx -> Try(Setup, Scm.Problem)
	setup_form = |sx| {
		(xs, pos) = match sx {
			List(items, p) => (items, p)
			_ => return Err(Scm.bad(sx, "a setup item is a (NAME ...) form, got ${Scm.show(sx)}"))
		}
		n = match xs.get(0) {
			Ok(Sym(s, _)) => s
			_ => return Err({ pos, message: "a setup item starts with its name" })
		}
		entry = Step.setup_forms.find_first(|f| f.name == n) ? |_| { pos, message: "unknown setup form ${n}" }
		args = xs.drop_first(1)
		Step.check_arity(sx, entry.arity, args.len())?
		(got, c) = (entry.parse)({ src: Forms(args), at: 0, name: n, pos, nth: Unique, used_nth: Bool.False })?
		Step.done(c)?
		Ok(got)
	}

	## One setup item from the tokens of a line.
	setup_line : List(Tok), Scm.Pos -> Try(Setup, Scm.Problem)
	setup_line = |toks, pos| {
		head = toks.first() ? |_| { pos, message: "an empty setup line" }
		entry = Step.setup_forms.find_first(|f| f.name == head.text) ? |_| { pos: head.pos, message: "unknown setup form ${head.text}" }
		(got, c) = (entry.parse)({ src: Toks(toks.drop_first(1)), at: 0, name: head.text, pos: head.pos, nth: Unique, used_nth: Bool.False })?
		Step.done(c)?
		Ok(got)
	}
}

# ------------------------------------------------------------------ tests

## The message of a spec that does not parse, as `LINE:COLUMN: message`.
problem_of : Str -> Str
problem_of = |text|
	match Step.parse(text) {
		Ok(_) => "parsed"
		Err(p) => Scm.describe(p)
	}

## The design's example (docs/BOINK_SPECS.md 3.3).
counter : Str
counter =
	\\(test "Counter: two clicks up, one down"
	\\  (steps
	\\    (click (role button :name "+"))
	\\    (expect-calls 1)
	\\    (click (role button :name "+"))
	\\    (click (role button :name "-"))
	\\    (expect-text (label "count") "1")
	\\    (expect-law)
	\\    (only blitz dvui (size 320 200))))

expect {
	plus = { by: Role({ role: "button", name: "+" }), nth: Unique }
	match Step.parse(counter) {
		Ok(spec) =>
			spec.name == "Counter: two clicks up, one down"
				and spec.setup == []
				and spec.steps.map(|p| p.step) == [Click(plus, Step.ptr0), ExpectCalls(1), Click(plus, Step.ptr0), Click({ by: Role({ role: "button", name: "-" }), nth: Unique }, Step.ptr0), ExpectText({ by: Label("count"), nth: Unique }, "1"), ExpectLaw, Size({ width: 320, height: 200, scale: 1 })]
				and spec.steps.map(|p| p.only) == [[], [], [], [], [], [], [Blitz, Dvui]]
				and spec.steps.map(|p| p.pos.line) == [3, 4, 5, 6, 7, 8, 9]
		Err(_) => Bool.False
	}
}

## Locators: every kind, `:nth`, a role as a string.
expect {
	text =
		\\(test "l" (steps
		\\  (click (css "#inc" :nth 2))
		\\  (click (text "Hi"))
		\\  (click (test-id "t" :nth 0))
		\\  (click (role "link" :nth 1 :name "Home"))))
	Step.parse(text).map_ok(|s| s.steps.map(|p| p.step))
		== Ok([Click({ by: Css("#inc"), nth: Nth(2) }, Step.ptr0), Click({ by: Text("Hi"), nth: Unique }, Step.ptr0), Click({ by: TestId("t"), nth: Nth(0) }, Step.ptr0), Click({ by: Role({ role: "link", name: "Home" }), nth: Nth(1) }, Step.ptr0)])
}

## The steps of a spec, or none.
steps_of : Str -> List(Step)
steps_of = |source| Step.parse(source).map_ok(|spec| spec.steps.map(|p| p.step)) ?? []

## Setup, keyword steps and defaults.
expect {
	source = "(test \"s\" (setup (app \"examples/counter_l3/main.roc\") (args \"--x\") (seed 7) (initial-location \"/a\") (file \"a.txt\" \"text/plain\" \"hi\")) (steps (expect-law)))"
	Step.parse(source).map_ok(|spec| spec.setup) == Ok([App({ path: "examples/counter_l3/main.roc", view: Html }), Args("--x"), Seed(7), InitialLocation("/a"), File({ name: "a.txt", mime: "text/plain", text: "hi" })])
}
expect steps_of("(test \"s\" (steps (stub-http \"u\" :url \"/api\" :status 200 :body \"{}\" :headers ((\"a\" \"b\")))))") == [StubHttp({ label: "u", url: "/api", status: 200, body: "{}", headers: [{ name: "a", value: "b" }], after: 0, chunks: [], every: 0 })]
expect steps_of("(test \"s\" (steps (stub-http \"u\" :url \"/s\" :status 200 :after 250 :chunks (\"a\" \"b\") :every 40)))") == [StubHttp({ label: "u", url: "/s", status: 200, body: "ab", headers: [], after: 250, chunks: ["a", "b"], every: 40 })]
expect steps_of("(test \"s\" (steps (expect-request :url \"/a\" :method \"POST\" :header (\"X\" \"1\") :header (\"Y\" \"2\") :body \"{}\" :count 2)))") == [ExpectRequest({ url: "/a", method: "POST", headers: [{ name: "X", value: "1" }, { name: "Y", value: "2" }], body: Is("{}"), count: 2 })]
expect steps_of("(test \"s\" (steps (expect-request :url \"/a\" :method \"GET\")))") == [ExpectRequest({ url: "/a", method: "GET", headers: [], body: Any, count: 1 })]
expect steps_of("(test \"s\" (steps (stub-http-reject \"r\" :kind timeout :detail \"\")))") == [StubHttpReject({ label: "r", kind: Timeout, detail: "" })]
expect steps_of("(test \"s\" (steps (press \"Control+Shift+a\")))") == [Press({ target: Focused, chord: { ctrl: Bool.True, alt: Bool.False, shift: Bool.True, meta: Bool.False, primary: Bool.False, key: "a" }, code: "", composing: Bool.False, altgraph: Bool.False })]

## KE0: `Primary+` (Control on the spec, web and Blitz runners off Apple, Command on macOS)
## and the key options `:code`, `:composing` and `:altgraph`, in any order, after the chord.
expect steps_of("(test \"s\" (steps (press \"Primary+Shift+s\")))") == [Press({ target: Focused, chord: { ctrl: Bool.False, alt: Bool.False, shift: Bool.True, meta: Bool.False, primary: Bool.True, key: "s" }, code: "", composing: Bool.False, altgraph: Bool.False })]
expect steps_of("(test \"s\" (steps (press \"S\" :code \"KeyS\")))") == [Press({ target: Focused, chord: { ctrl: Bool.False, alt: Bool.False, shift: Bool.False, meta: Bool.False, primary: Bool.False, key: "S" }, code: "KeyS", composing: Bool.False, altgraph: Bool.False })]
expect steps_of("(test \"s\" (steps (press \"Enter\" :composing)))") == [Press({ target: Focused, chord: { ctrl: Bool.False, alt: Bool.False, shift: Bool.False, meta: Bool.False, primary: Bool.False, key: "Enter" }, code: "", composing: Bool.True, altgraph: Bool.False })]
expect steps_of("(test \"s\" (steps (press (label \"a\") \"Control+Alt+@\" :altgraph :code \"KeyQ\")))") == [Press({ target: At({ by: Label("a"), nth: Unique }), chord: { ctrl: Bool.True, alt: Bool.True, shift: Bool.False, meta: Bool.False, primary: Bool.False, key: "@" }, code: "KeyQ", composing: Bool.False, altgraph: Bool.True })]
expect Step.chord_text({ ctrl: Bool.False, alt: Bool.True, shift: Bool.True, meta: Bool.False, primary: Bool.True, key: "s" }) == "Primary+Alt+Shift+s"
expect steps_of("(test \"s\" (steps (only blitz (ime preedit \"ka\"))))") == [Ime(Preedit({ text: "ka", cursor: AtEnd }))]
expect steps_of("(test \"s\" (steps (only blitz (ime clear-commit \"ka\"))))") == [Ime(ClearCommit("ka"))]
expect steps_of("(test \"s\" (steps (only web (answer-port 1 too-large))))") == [AnswerPort({ occurrence: 1, answer: TooLarge })]

## for_host: the core steps and the host's own; a step native cannot run.
expect {
	text =
		\\(test "h" (steps (click (label "a")) (only blitz (labels)) (only web native (expect-law))))
	spec = Step.parse(text) ?? { name: "", setup: [], steps: [] }
	blitz = Step.for_host(spec, Blitz).map_ok(|ps| ps.map(|p| p.step))
	native = Step.for_host(spec, Native).map_ok(|ps| ps.map(|p| p.step))
	blitz == Ok([Click({ by: Label("a"), nth: Unique }, Step.ptr0), Labels]) and native == Ok([Click({ by: Label("a"), nth: Unique }, Step.ptr0), ExpectLaw])
}

expect {
	spec = Step.parse("(test \"a\" (steps\n  (expect-allocs \"add\")))") ?? { name: "", setup: [], steps: [] }
	Step.for_host(spec, Native).map_err(Scm.describe) == Err("2:3: expect-allocs does not run on native: the native runner has no allocator; put it in (only ...) for the other hosts")
}

## The DVUI walk: the engine driver's steps and its own (pointer, boxes,
## theme); the engine refuses those; a `dvui` host line is a step of the walk.
expect {
	text =
		\\(test "w" (setup (app "a.roc" dvui)) (steps (pointer-move (label "a")) (only dvui-walk (scheme dark) (host slide "#s" 3))))
	spec = Step.parse(text) ?? { name: "", setup: [], steps: [] }
	walk = Step.for_host(spec, DvuiWalk).map_ok(|ps| ps.map(|p| p.step))
	engine = Step.for_host(spec, Dvui).map_err(Scm.describe)
	walk == Ok([PointerMove({ by: Label("a"), nth: Unique }, Step.ptr0), Scheme(Dark), Host({ words: ["slide", "#s", "3"], nth: Unique })])
		and engine == Err("1:45: pointer-move does not run on dvui: the DVUI driver does not read it yet; put it in (only ...) for the other hosts")
		and Step.view_of(DvuiWalk) == Dvui
		and Step.app_for({ name: "n", setup: [], steps: [] }, DvuiWalk) == Err("the dvui-walk runner needs an app of the dvui vocabulary: (setup (app \"PATH.roc\" dvui))")
}
expect problem_of("(test \"t\" (steps (only dvui (host dvui click \"#a\"))))") == "1:29: host dvui has a spec step: write (only dvui-walk (host ...))"
expect problem_of("(test \"t\" (steps (only dvui-walk (host hover \"#a\"))))") == "1:34: host hover has a spec step: write (pointer-move ...)"

## The web runner's refusals: a core step, and a step of its own `only` block.
expect {
	spec = Step.parse("(test \"a\" (steps\n  (stub-http \"u\" :url \"/a\" :status 200 :after 5 :body \"\")\n  (run-effect 1)\n  (expect-pending-effects 0)))") ?? { name: "", setup: [], steps: [] }
	Step.for_host(spec, Web).is_ok()
}
expect {
	spec = Step.parse("(test \"a\" (steps\n  (stub-http \"u\" :url \"/a\" :status 200 :chunks (\"x\"))))") ?? { name: "", setup: [], steps: [] }
	Step.for_host(spec, Web).is_ok()
}
expect {
	spec = Step.parse("(test \"a\" (steps (only web native (expect-tasks \"p\"))))") ?? { name: "", setup: [], steps: [] }
	Step.for_host(spec, Web).map_err(Scm.describe) == Err("1:35: expect-tasks does not run on web: the web host keeps no names of task nodes; (host expect running N) counts its running tasks")
		and Step.for_host(spec, Native).is_ok()
}

## The checks of the check host's debug check run on the web only (SP5g): TestHost has
## none, and the Blitz, DVUI and macOS drivers do not read them.
expect {
	spec = Step.parse("(test \"p\" (steps (expect-promise \"broken promise: x\") (expect-law-fail \"render a, live DOM b\")))") ?? { name: "", setup: [], steps: [] }
	Step.for_host(spec, Web).map_ok(|ps| ps.map(|p| p.step)) == Ok([ExpectPromise("broken promise: x"), ExpectLawFail("render a, live DOM b")])
		and Step.for_host(spec, Native).map_err(Scm.describe) == Err("1:18: expect-promise does not run on native: TestHost has no debug check: its broken promises and the render law's first failure are the check host's (web); put it in (only ...) for the other hosts")
		and [Blitz, Dvui, DvuiWalk, Macos].all(|h| Step.for_host(spec, h).is_err())
}

## The web runner seeds the store and runs the storage steps (SP5j) and the steps of picked
## files and saves (SP5f); so do the Blitz host (ST1c) and the DVUI drivers (ST1b).
expect {
	spec = Step.parse("(test \"s\" (setup (local-storage \"k\" \"v\") (session-storage \"t\" \"1\")) (steps (reload) (expect-storage \"k\" \"v\") (expect-no-storage \"x\")))") ?? { name: "", setup: [], steps: [] }
	saved = Step.parse("(test \"s\" (setup (file \"a.txt\" \"text/plain\" \"hi\")) (steps (files (css \"#f\") \"a.txt\") (drop (css \"#f\") \"a.txt\") (expect-saved \"a.txt\" \"hi\")))") ?? { name: "", setup: [], steps: [] }
	Step.for_host(spec, Web).map_ok(|ps| ps.len()) == Ok(3)
		and Step.for_host(spec, Blitz).map_ok(|ps| ps.len()) == Ok(3)
		and Step.for_host(saved, Web).map_ok(|ps| ps.len()) == Ok(3)
		and Step.for_host(saved, Blitz).map_ok(|ps| ps.len()) == Ok(3)
		and Step.for_host(spec, Dvui).map_ok(|ps| ps.len()) == Ok(3)
		and Step.for_host(saved, DvuiWalk).map_ok(|ps| ps.len()) == Ok(3)
}

## `storage-changed` (ST8): a key another window changed, with a value or (one word) removed; it
## runs on the web, native, Blitz and DVUI runners and not on the macOS one.
expect {
	spec = Step.parse("(test \"s\" (steps (storage-changed \"k\" \"v\") (storage-changed \"k\")))") ?? { name: "", setup: [], steps: [] }
	steps = spec.steps.map(|p| p.step)
	steps == [StorageChanged({ key: "k", value: Ok("v") }), StorageChanged({ key: "k", value: Err(Removed) })]
		and [Web, Native, Blitz, Dvui, DvuiWalk].all(|h| Step.for_host(spec, h).map_ok(|ps| ps.len()) == Ok(2))
		and Step.for_host(spec, Macos).is_err()
		and Step.parse("(test \"s\" (steps (storage-changed)))").is_err()
		and Step.parse("(test \"s\" (steps (storage-changed \"a\" \"b\" \"c\")))").is_err()
}

## SP5f: `pointer-up` is a core step (native, web and Blitz since EV3);
## `drag` is a host step of the Blitz and web runners.
expect {
	up = Step.parse("(test \"p\" (steps (pointer-up (css \"#a\"))))") ?? { name: "", setup: [], steps: [] }
	drag = Step.parse("(test \"d\" (steps (only blitz web (drag (css \"#a\") 0.5 0.5 0.1 0.5))))") ?? { name: "", setup: [], steps: [] }
	Step.for_host(up, Web).is_ok()
		and Step.for_host(up, Native).is_ok()
		and Step.for_host(up, Blitz).is_ok()
		and Step.for_host(drag, Web).map_ok(|ps| ps.len()) == Ok(1)
		and Step.for_host(drag, Blitz).map_ok(|ps| ps.len()) == Ok(1)
}

## Ten bad specs, each with its error at its line and column.
expect problem_of("(test \"t\" (steps (fill (label \"a\") \"b)))") == "1:36: unterminated string"
expect problem_of("(test \"t\" (steps (click (label \"a\")))))") == "1:39: expected exactly one top-level s-expression"
expect problem_of("(test \"t\"\n  (steps\n    (click (label \"a\"))\n    (clik (label \"a\"))))") == "4:5: unknown step clik"
expect problem_of("(test \"t\" (steps (dblclick (label \"a\") (label \"b\"))))") == "1:18: dblclick takes 1 argument(s), got 2"
expect problem_of("(test \"t\" (steps (click (button \"+\"))))") == "1:25: unknown locator kind button; expected role, label, text, test-id or css"
expect problem_of("(test \"t\" (steps (click (role button))))") == "1:25: a role locator is (role ROLE :name \"NAME\"), optionally with :nth K"
expect problem_of("(test \"t\" (steps\n  (labels)))") == "2:3: labels is a host step; put it in (only HOST ...)"
expect problem_of("(test \"t\" (steps (expect-rows (css \"list\") 5)))") == "1:18: expect-rows is a host step; put it in (only HOST ...)"
expect problem_of("(test \"t\" (steps (only mac (labels))))") == "1:24: unknown host mac; a host is native, web, blitz, dvui, dvui-walk, macos or android"
expect problem_of("(test \"t\" (steps (only web (only dvui (labels)))))") == "1:28: only blocks do not nest"
expect problem_of("(test \"t\" (steps (until 3000 (click (label \"a\")))))") == "1:30: until repeats a check (an expect- step), got click"
expect problem_of("(test \"t\" (setup (args \"a\")))") == "1:1: the test has no (steps ...) section"
expect problem_of("(test \"t\" (setup (args \"a\") (args \"b\")) (steps (expect-law)))") == "1:29: args is given more than once"
expect problem_of("(test \"t\" (steps (expect-checked (label \"a\") yes)))") == "1:46: the expected value must be true or false, got yes"
expect problem_of("(test \"t\" (steps (run-effect 0)))") == "1:30: the effect occurrence is one-based"
expect problem_of("(test \"t\" (steps (press \"Shift+Shift+a\")))") == "1:25: press repeats Shift"
expect problem_of("(test \"t\" (steps (press \"Primary+Primary+a\")))") == "1:25: press repeats Primary"
expect problem_of("(test \"t\" (steps (press \"a\" :code)))") == "1:29: press :code needs a code, such as \"KeyS\""
expect problem_of("(test \"t\" (steps (press \"a\" :code :composing)))") == "1:29: press :code needs a code, such as \"KeyS\""
expect problem_of("(test \"t\" (steps (press \"a\" :code \"\")))") == "1:35: press :code needs a code, such as \"KeyS\""
expect problem_of("(test \"t\" (steps (press \"a\" :shift)))") == "1:29: press takes :code CODE, :composing and :altgraph, got :shift"
expect problem_of("(test \"t\" (steps (press \"a\" :composing :composing)))") == "1:40: :composing is given twice"

## KE0: the macOS runner reads `Primary+` (Command) and refuses the key options; the DVUI
## drivers refuse both (their press reads a key name only).
expect {
	spec = |step| Step.parse("(test \"m\" (steps ${step}))") ?? { name: "", setup: [], steps: [] }
	primary = spec("(press \"Primary+k\")")
	code = spec("(press \"k\" :code \"KeyK\")")
	composing = spec("(press \"Enter\" :composing)")
	altgraph = spec("(press \"@\" :altgraph)")
	[Native, Web, Blitz, Macos].all(|h| Step.for_host(primary, h).is_ok())
		and [Native, Web, Blitz].all(|h| [code, composing, altgraph].all(|s| Step.for_host(s, h).is_ok()))
		and Step.for_host(code, Macos).map_err(Scm.describe) == Err("1:18: press does not run on macos: the macOS runner presses a chord at the shortcuts (a declared <shortcut>); :code, :composing and :altgraph are options of the key events of the web, Blitz and spec runners; put it in (only ...) for the other hosts")
		and [composing, altgraph].all(|s| Step.for_host(s, Macos).is_err())
		and Step.for_host(primary, Dvui).map_err(Scm.describe) == Err("1:18: press does not run on dvui: the DVUI drivers read a key name only, with no Primary+ and no key option; put it in (only ...) for the other hosts")
		and [code, composing, altgraph].all(|s| Step.for_host(s, DvuiWalk).is_err())
		and Step.for_host(spec("(press \"Control+a\")"), DvuiWalk).is_ok()
}

## The focus steps run on every runner (M6, M7 on macOS; FS1 on Blitz, the DVUI engine
## driver and the DVUI walk).
expect {
	spec = |step| Step.parse("(test \"f\" (steps ${step}))") ?? { name: "", setup: [], steps: [] }
	steps = ["(focus (css \"a\"))", "(blur (css \"a\"))", "(expect-focused (css \"a\"))"].map(spec)
	[Native, Web, Macos, Blitz, Dvui, DvuiWalk].all(|h| steps.all(|s| Step.for_host(s, h).is_ok()))
}
expect problem_of("(test \"t\" (steps (stub-http \"u\" :url \"/a\" :status 42 :body \"\")))") == "1:51: :status must be 100 to 999"
expect problem_of("(test \"t\" (steps (stub-http \"u\" :url \"/a\" :status 200 :body \"x\" :chunks (\"a\"))))") == "1:61: :body and :chunks are alternatives: the chunks are the body"
expect problem_of("(test \"t\" (steps (stub-http \"u\" :url \"/a\" :status 200 :body \"x\" :every 5)))") == "1:18: :every spaces the :chunks of a stream: give :chunks"
expect problem_of("(test \"t\" (steps (stub-http \"u\" :url \"/a\" :status 200 :chunks ())))") == "1:63: :chunks names at least one chunk"
expect problem_of("(test \"t\" (steps (expect-request :url \"/a\")))") == "1:18: expect-request needs :method"
expect problem_of("(test \"t\" (steps (expect-request :method \"GET\" :nope 1)))") == "1:48: expect-request takes :url, :method, :header, :body and :count, got :nope"
expect problem_of("(test \"t\" (steps (expect-request :url \"/a\" :method \"GET\" :count 1 :count 2)))") == "1:67: :count is given twice"
expect {
	spec = Step.parse("(test \"a\" (steps\n  (expect-request :url \"/a\" :method \"GET\")))") ?? { name: "", setup: [], steps: [] }
	Step.for_host(spec, Web).is_ok()
}
expect problem_of("(test \"t\" (steps (only blitz (until 100 (expect-rect (css \"#a\") 1 2 3 4)))))") == "parsed"
expect problem_of("(test \"t\" (steps (until 100 (host expect running 0))))") == "1:18: until is a host step; put it in (only HOST ...)"

## The checkpoint (RT1b, docs/BOINK_SPECS.md 17): a name, then :at-most and :skip in either
## order, the kinds kept in the order of `react_kinds`; every runner but macOS reads it.
expect {
	text =
		\\(test "r" (steps (click (css "#a")) (expect-react "plus") (only web blitz (expect-react "drop" :skip holes writes :at-most all))))
	spec = Step.parse(text) ?? { name: "", setup: [], steps: [] }
	spec.steps.map(|p| p.step) == [Click({ by: Css("#a"), nth: Unique }, Step.ptr0), ExpectReact({ name: "plus", at_most: [], skip: [] }), ExpectReact({ name: "drop", at_most: ["all"], skip: ["writes", "holes"] })]
		and Step.for_host(spec, Dvui).is_ok()
		and Step.for_host(spec, DvuiWalk).is_ok()
		and Step.for_host(spec, Native).is_ok()
		and Step.for_host(spec, Macos).map_err(Scm.describe) == Err("1:37: expect-react does not run on macos: the macOS runner reads no reactivity counters yet (RT1b: native, web, blitz, dvui and dvui-walk); put it in (only ...) for the other hosts")
		and Step.is_check(ExpectReact({ name: "plus", at_most: [], skip: [] }))
}
expect problem_of("(test \"t\" (steps (expect-react \"a\") (only web (expect-react \"a\"))))") == "1:47: expect-react \"a\" is given twice; a checkpoint name is unique in the spec"
expect problem_of("(test \"t\" (steps (expect-react \"\")))") == "1:32: the checkpoint name must not be empty"
expect problem_of("(test \"t\" (steps (expect-react \"a\" :at-most running)))") == "1:45: running is a gauge (a value at the checkpoint): :at-most is for the counts of a window"
expect problem_of("(test \"t\" (steps (expect-react \"a\" :skip calls :skip keys)))") == "1:48: :skip is given twice"
expect problem_of("(test \"t\" (steps (expect-react \"a\" :skip law)))") == "1:42: unknown kind law; expected calls, keys, ix, awaits, settles, updates, writes, starts, cancels, ends, running, blocks or holes"
expect problem_of("(test \"t\" (steps (expect-react \"a\" :at-most)))") == "1:36: :at-most names at least one kind"
expect problem_of("(test \"t\" (steps (expect-react \"a\" :at-most calls :skip calls)))") == "1:57: calls is at most and skipped; a kind is in one list"
expect problem_of("(test \"t\" (steps (expect-react \"a\" :skip writes :at-most calls writes)))") == "1:64: writes is at most and skipped; a kind is in one list"

## Text is no keyword and no kind in a form: symbols only (a step line has no quotes to
## tell them apart: its tokens are words, as for every step).
expect problem_of("(test \"t\" (steps (expect-react \"a\" \":skip\" \"calls\")))") == "1:36: :at-most or :skip must be a bare word, got \":skip\""
expect problem_of("(test \"t\" (steps (expect-react \"a\" :skip \"calls\")))") == "1:42: a kind must be a bare word, got \"calls\""
expect problem_of("(test \"t\" (steps (expect-react \"a\" :at-most all calls)))") == "1:36: :at-most all names every delta kind; it takes no other"
expect problem_of("(test \"t\" (steps (expect-react \"a\" calls)))") == "1:36: expect-react takes :at-most KIND... and :skip KIND..., got calls"
expect problem_of("(test \"t\" (steps (until 100 (expect-react \"a\"))))") == "1:29: until repeats a check; expect-react is a checkpoint, taken once"

## The action steps start a checkpoint's window; checks, marks, reports and staged answers do not.
expect {
	l = { by: Css("#a"), nth: Unique }
	[Click(l, Step.ptr0), Advance(5), Wait(1), Fill(l, "x"), Reload, Host({ words: ["toggle", "#a"], nth: Unique })].all(Step.is_action)
		and ![ExpectLaw, ExpectReact({ name: "a", at_most: [], skip: [] }), ExpectText(l, "x"), Until({ ms: 5, check: ExpectLaw }), MarkNode(l, "m"), Mark("m"), Labels, Screenshot("a.png"), Dump, AnswerPort({ occurrence: 1, answer: TooLarge }), Host({ words: ["expect", "running", "0"], nth: Unique })].any(Step.is_action)
}

## The macOS animation checks (host steps).
expect steps_of("(test \"s\" (steps (only macos (expect-anim (text \"hi\" :nth 1) \"opacity=0.5 my=0.25\") (expect-leaving 1) (motion reduce))))") == [ExpectAnim({ by: Text("hi"), nth: Nth(1) }, "opacity=0.5 my=0.25"), ExpectLeaving(1), Motion(Reduce)]

## The drawing surface steps (host steps).
## Menus (MS-M2): a path of titles in the bar, a context menu and a menu button at an element,
## and a menu-bar item's state; each is a host step of the macOS runner.
expect steps_of("(test \"s\" (steps (only macos (menu \"File\" \"New Note\") (context-menu (text \"A\") \"Delete\") (menu-button (role button :name \"Add\") \"More\" \"Ring\") (expect-menu-item checked \"Note\" \"Sort By\" \"Title\"))))") == [Menu(["File", "New Note"]), ContextMenu({ by: Text("A"), nth: Unique }, ["Delete"]), MenuButton({ by: Role({ role: "button", name: "Add" }), nth: Unique }, ["More", "Ring"]), ExpectMenuItem({ state: "checked", path: ["Note", "Sort By", "Title"] })]

expect steps_of("(test \"s\" (steps (only macos (status-item \"watch\" \"Start\") (status-item \"bare\"))))") == [StatusItem(["watch", "Start"]), StatusItem(["bare"])]

## The quit (MS-L1): host steps of the macOS runner; `close-window` and `expect-held` are core.
expect steps_of("(test \"s\" (steps (close-window) (expect-held \"close\") (only macos (quit) (answer-question \"Discard\") (expect-quit done))))") == [CloseWindow, ExpectHeld("close"), Quit, AnswerQuestion("Discard"), ExpectQuit("done")]
expect steps_of("(test \"s\" (steps (only macos (reopen) (expect-running))))") == [Reopen, ExpectRunning]

expect steps_of("(test \"s\" (steps (only macos (frame 100) (step-source \"synthetic.wave\" 2) (expect-surfaces 1 1 100) (expect-scene (css \"surface\") \"(save) (restore)\"))))") == [Frame(100), StepSource({ source: "synthetic.wave", count: 2 }), ExpectSurfaces({ shown: 1, ticking: 1, time: 100 }), ExpectScene({ by: Css("surface"), nth: Unique }, "(save) (restore)")]

## The worker steps (host steps, macOS M18).
expect steps_of("(test \"s\" (steps (only macos (worker-pool 2) (await-work) (expect-workers :running 1 :timed-out 0))))") == [WorkerPool(2), AwaitWork, ExpectWorkers([{ name: "running", count: 1 }, { name: "timed-out", count: 0 }])]
expect problem_of("(test \"t\" (steps (only macos (expect-workers :busy 1))))") == "1:52: unknown worker count busy; expected limit, live, running, queued, started, answered, lost, stopped, timed-out, dropped"
expect problem_of("(test \"t\" (steps (only macos (expect-anim (css \"text\") \"alpha=1\"))))") == "1:56: unknown animated value alpha; expected opacity, dx, dy, mx, my, sx, sy, rotate, m12, m21, fx or fy"
expect problem_of("(test \"t\" (steps (only macos (expect-anim (css \"text\") \"opacity=x\"))))") == "1:56: the value of opacity is not a number: x"
expect problem_of("(test \"t\" (steps (expect-leaving 0)))") == "1:18: expect-leaving is a host step; put it in (only HOST ...)"

# Why `Native.check` refuses the effect steps (`Native.run!` runs them).
no_effects : Str
no_effects = "Native.check runs no effect (roc test); Native.run! on the spec platform does (zig build spec-native)"

## The typed parity checks (docs/BOINK_SPECS.md 6.5): core steps of the web and
## Blitz runners; native and DVUI refuse them, with their reasons; a Blitz
## host line of the same check is an error.
expect {
	text =
		\\(test "p" (steps
		\\  (expect-css (css "#a") opacity "1")
		\\  (expect-animating false)
		\\  (expect-animations (css "#a") 2 subtree)
		\\  (expect-animations (css "#b") 0)
		\\  (expect-keyframes 9)
		\\  (expect-frames 4)
		\\  (expect-scroll 0 948)
		\\  (size 200 300)
		\\  (expect-entry (css "#log") "a1 start")))
	a = { by: Css("#a"), nth: Unique }
	steps_of(text)
		== [
			ExpectCss({ target: a, prop: "opacity", value: "1" }),
			ExpectAnimating(Bool.False),
			ExpectAnimations({ target: a, count: 2, subtree: Bool.True }),
			ExpectAnimations({ target: { by: Css("#b"), nth: Unique }, count: 0, subtree: Bool.False }),
			ExpectKeyframes(9),
			ExpectFrames(4),
			ExpectScroll({ x: 0, y: 948 }),
			Size({ width: 200, height: 300, scale: 1 }),
			ExpectEntry({ by: Css("#log"), nth: Unique }, "a1 start"),
		]
}
expect {
	spec = Step.parse("(test \"a\" (steps (expect-css (css \"#a\") opacity \"1\")))") ?? { name: "", setup: [], steps: [] }
	Step.for_host(spec, Web).is_ok()
		and Step.for_host(spec, Blitz).is_ok()
		and Step.for_host(spec, Native).map_err(Scm.describe) == Err("1:18: expect-css does not run on native: TestHost has no layout, style or animation clock (the web and Blitz runners have); put it in (only ...) for the other hosts")
		and Step.for_host(spec, Dvui).map_err(Scm.describe) == Err("1:18: expect-css does not run on dvui: DVUI has no CSS animations or computed style; the walk's animation checks are host lines (expect tween, expect transitions); put it in (only ...) for the other hosts")
}
expect {
	spec = Step.parse("(test \"a\" (steps (expect-entry (css \"#a\") \"x\")))") ?? { name: "", setup: [], steps: [] }
	Step.for_host(spec, Web).is_ok() and Step.for_host(spec, Blitz).is_ok() and Step.for_host(spec, DvuiWalk).is_err()
}
expect problem_of("(test \"t\" (steps (only blitz (host expect css \"#a\" opacity \"1\"))))") == "1:30: host expect has a spec step: write (expect-css ...)"
expect problem_of("(test \"t\" (steps (only blitz (host expect entry \"#a\" \"x\"))))") == "1:30: host expect has a spec step: write (expect-entry ...)"

## The served-page checks and the web setup (docs/BOINK_SPECS.md 6.6).
expect {
	source = "(test \"s\" (setup (page \"/items/3\") (hosts web)) (steps (expect-status \"/items/3\" 200) (expect-header \"/x.js\" content-type \"text/javascript\") (expect-body-has \"/\" \"<div\") (expect-body-lacks \"https://a.test/\" \"</script><!--\") (expect-hydrated)))"
	match Step.parse(source) {
		Ok(spec) =>
			spec.setup == [Page("/items/3"), Hosts([Web])]
				and spec.steps.map(|p| p.step) == [ExpectStatus({ url: "/items/3", status: 200 }), ExpectHeader({ url: "/x.js", name: "content-type", value: "text/javascript" }), ExpectBodyHas({ url: "/", text: "<div" }), ExpectBodyLacks({ url: "https://a.test/", text: "</script><!--" }), ExpectHydrated]
				and Step.runs_on(spec, Web)
				and !Step.runs_on(spec, Native)
				and !Step.runs_on(spec, Blitz)
		Err(_) => Bool.False
	}
}
expect problem_of("(test \"s\" (steps (expect-status \"items\" 200)))") == "1:33: a URL is a path on the run's base URL (/...) or an http:// or https:// URL, got \"items\""
expect problem_of("(test \"s\" (steps (expect-status \"/\" 99)))") == "1:37: an HTTP status is 100 to 999"
expect problem_of("(test \"s\" (steps (expect-body-has \"/\" \"\")))") == "1:39: the text must not be empty"
expect problem_of("(test \"s\" (setup (hosts web web)) (steps (expect-law)))") == "1:29: host web is named twice"
expect problem_of("(test \"s\" (setup (hosts browser)) (steps (expect-law)))") == "1:25: unknown host browser; a host is native, web, blitz, dvui, dvui-walk, macos or android"

## `bare` (docs/BOINK_SPECS.md 6.11): no arguments, once, and not with a served page.
expect {
	spec = Step.parse("(test \"b\" (setup (app \"a.roc\") (bare)) (steps (expect-law)))") ?? { name: "", setup: [], steps: [] }
	spec.setup == [App({ path: "a.roc", view: Html }), Bare] and Step.runs_on(spec, Blitz) and Step.runs_on(spec, Dvui)
}
expect problem_of("(test \"b\" (setup (bare) (bare)) (steps (expect-law)))") == "1:25: bare is given more than once"
expect problem_of("(test \"b\" (setup (page \"/p\") (bare)) (steps (expect-law)))") == "1:30: bare is for an app's page on serve.mjs; a served page (page ...) is opened as its server sends it"
expect problem_of("(test \"b\" (setup (bare yes)) (steps (expect-law)))") == "1:18: bare takes 0 argument(s), got 1"

## A served page has no test clock: the web runner refuses its clock steps, also in
## an `until` and in an `only web` block; other runners and app pages keep them.
expect {
	served = Step.parse("(test \"p\" (setup (page \"/a\")) (steps (expect-law) (only web (until 50 (expect-frames 1)))))") ?? { name: "", setup: [], steps: [] }
	app_page = Step.parse("(test \"a\" (setup (app \"a.roc\")) (steps (advance 5)))") ?? { name: "", setup: [], steps: [] }
	Step.page_refusal(served, Web).map_err(Scm.describe) == Err("1:61: until does not run on web: it needs the test clock, which a served page (page ...) has not (serve.mjs gives it only to its /NAME/ pages)")
		and Step.page_refusal(served, Native) == Ok({})
		and Step.page_refusal(app_page, Web) == Ok({})
}

## The port hooks and the `resub` hook both wrap the wasm exports: the web runner
## refuses the first port step of a spec with `(host resub)`; native and a spec without
## `resub` keep them.
expect {
	both = Step.parse("(test \"p\" (steps (expect-law) (emit-port \"in\" \"1\") (only web (host resub))))") ?? { name: "", setup: [], steps: [] }
	ports = Step.parse("(test \"p\" (steps (emit-port \"in\" \"1\") (expect-port-sent \"out\" 1 \"2\")))") ?? { name: "", setup: [], steps: [] }
	Step.port_refusal(both, Web).map_err(Scm.describe) == Err("1:31: emit-port does not run on web with (host resub): the port hooks and the resub hook both wrap the wasm exports (test-ports.js, test-resub.js); put them in two specs")
		and Step.port_refusal(both, Native) == Ok({})
		and Step.port_refusal(ports, Web) == Ok({})
}

## A spec with no `hosts` runs everywhere; a served-page check is refused off the web.
expect {
	match Step.parse("(test \"s\" (steps (expect-hydrated)))") {
		Ok(spec) =>
			Step.runs_on(spec, Native)
				and Step.for_host(spec, Native).map_err(Scm.describe) == Err("1:18: expect-hydrated does not run on native: a check of a served page (an HTTP response, hydration); the web runner reads it; put it in (only ...) for the other hosts")
				and Step.for_host(spec, Web).is_ok()
		Err(_) => Bool.False
	}
}

## `expect-adopted` (DP2): a served-page check with no argument, refused off the web.
expect {
	match Step.parse("(test \"s\" (steps (expect-adopted)))") {
		Ok(spec) =>
			spec.steps.map(|p| p.step) == [ExpectAdopted]
				and Step.for_host(spec, Native).map_err(Scm.describe) == Err("1:18: expect-adopted does not run on native: a check of a served page (an HTTP response, hydration); the web runner reads it; put it in (only ...) for the other hosts")
				and Step.for_host(spec, Web).is_ok()
		Err(_) => Bool.False
	}
}

## The web host lines (`Step.web_host`, SP4a): `resub` runs on the web in an `only web`
## block; another host line there is refused, and native refuses `resub` too.
expect {
	text =
		\\(test "r" (steps (only web (host resub)) (only web native (host toggle "#a"))))
	spec = Step.parse(text) ?? { name: "", setup: [], steps: [] }
	resub = Step.parse("(test \"r\" (steps (only web native (host resub))))") ?? { name: "", setup: [], steps: [] }
	Step.for_host(spec, Web).map_err(Scm.describe) == Err("1:59: host does not run on web: a host step of another runner")
		and Step.for_host(resub, Web).map_ok(|ps| ps.map(|p| p.step)) == Ok([Host({ words: ["resub"], nth: Unique })])
		and Step.for_host(resub, Native).map_err(Scm.describe) == Err("1:35: host does not run on native: a host step of another runner")
}

## The macOS host lines (LD3M): `sim` and `expect running N` run in an `only macos` block; another does not.
expect {
	ok = Step.parse("(test \"m\" (steps (only macos (host sim) (host expect running 0))))") ?? { name: "", setup: [], steps: [] }
	bad = Step.parse("(test \"m\" (steps (only macos (host resub))))") ?? { name: "", setup: [], steps: [] }
	Step.for_host(ok, Macos).map_ok(|ps| ps.len()) == Ok(2)
		and Step.for_host(bad, Macos).is_err()
}

## The field lines (JF1): `type`, `clipboard` and `expect selection` run on the web in an
## `only web blitz` block, and so does `ime`; a selection that is not two numbers does not.
expect {
	text =
		\\(test "f" (steps (only web blitz (host type "#a" "ab") (host clipboard "x") (host expect selection "#a" 1 2) (ime preedit "k" 1))))
	bad = Step.parse("(test \"f\" (steps (only web (host expect selection \"#a\" 1 z))))") ?? { name: "", setup: [], steps: [] }
	spec = Step.parse(text) ?? { name: "", setup: [], steps: [] }
	Step.for_host(spec, Web).map_ok(|ps| ps.len()) == Ok(4)
		and Step.for_host(bad, Web).is_err()
}

## `dispatch` (SP4e): a host step of the Blitz, DVUI and web runners, in an `only` block;
## its canonical line reads back to the same step; native refuses it.
expect {
	text =
		\\(test "d" (steps (only blitz dvui (dispatch (css "input" :nth 1) input "ro")) (only web native (dispatch (css "#a") focus ""))))
	spec = Step.parse(text) ?? { name: "", setup: [], steps: [] }
	d = Dispatch({ target: { by: Css("input"), nth: Nth(1) }, event: "input", data: "ro" })
	spec.steps.map(|p| p.step).first() == Ok(d)
		and Step.for_host(spec, Blitz).is_ok()
		and Step.for_host(spec, Dvui).is_ok()
		and Step.for_host(spec, Web).is_ok()
		and Step.for_host(spec, Native).map_err(Scm.describe) == Err("1:96: dispatch does not run on native: a host step of another runner")
}
# The web runner takes no data: the runtime reads it from the element.
expect {
	text = "(test \"d\" (steps (only web (dispatch (css \"#a\") input \"x\"))))"
	spec = Step.parse(text) ?? { name: "", setup: [], steps: [] }
	spec.steps.len() == 1
		and Step.for_host(spec, Web).map_err(Scm.describe) == Err("1:28: dispatch does not run on web: the web runtime reads an event's data from its element, so the web runner takes the data \"\" only")
}
expect problem_of("(test \"d\" (steps (dispatch (css \"#a\") input \"x\")))") == "1:18: dispatch is a host step; put it in (only HOST ...)"

## Row EV4: the pointer options, in a form and on a line, their errors, and the refusal on
## every runner but the native one.
expect {
	spec = |body| Step.parse("(test \"p\" (steps ${body}))") ?? { name: "", setup: [], steps: [] }
	one = |body| spec(body).steps.map(|p| p.step)
	opts = { ..Step.ptr0, button: Secondary, mods: ["Primary", "Shift"], kind: Pen, pressure: Set(0.5), id: 4 }
	a = { by: Css("#a"), nth: Unique }
	one("(click (css \"#a\"))") == [Click(a, Step.ptr0)]
		and one("(click (css \"#a\") :button secondary :mods \"Shift+Primary\" :kind pen :pressure 0.5 :id 4)") == [Click(a, opts)]
		and one("(click (css \"#a\") :clicks 2)") == [Click(a, { ..Step.ptr0, clicks: 2 })]
		and one("(context-click (css \"#a\") :kind touch)") == [ContextClick(a, { ..Step.ptr0, kind: Touch })]
		and one("(long-press (css \"#a\"))") == [LongPress(a, 500)]
		and one("(long-press (css \"#a\") :ms 300)") == [LongPress(a, 300)]
		and one("(pointer-cancel (css \"#a\") :id 2)") == [PointerCancel(a, { ..Step.ptr0, id: 2 })]
		and one("(wheel (css \"#a\") -40 :zoom :mods \"Control\")") == [Wheel(a, -40, { ..Step.ptr0, mods: ["Control"], zoom: Bool.True })]
}

expect problem_of("(test \"t\" (steps (click (css \"#a\") :zoom)))") == "1:36: click takes :button, :mods, :kind, :pressure, :clicks, :id, got :zoom"
expect problem_of("(test \"t\" (steps (context-click (css \"#a\") :button middle)))") == "1:44: context-click takes :mods, :kind, :pressure, :id, got :button"
expect problem_of("(test \"t\" (steps (click (css \"#a\") :id 1 :id 2)))") == "1:42: :id is given twice"
expect problem_of("(test \"t\" (steps (click (css \"#a\") :mods \"Shift+Shift\")))") == "1:36: :mods names a modifier twice: \"Shift+Shift\""
expect problem_of("(test \"t\" (steps (click (css \"#a\") :pressure 2)))") == "1:36: :pressure is 0 to 1"
expect problem_of("(test \"t\" (steps (long-press (css \"#a\") :id 1)))") == "1:41: long-press takes :ms, got :id"

## The macOS runner (EV7) reads the pointer options and the steps of a mouse and a pen, not a finger's.
expect {
	spec = |body| Step.parse("(test \"p\" (steps ${body}))") ?? { name: "", setup: [], steps: [] }
	pen = spec("(pointer-down (css \"#a\") :button secondary :mods \"Primary+Shift\" :kind pen :pressure 0.5 :id 7)")
	steps = spec("(context-click (css \"#a\")) (pointer-cancel (css \"#a\")) (wheel (css \"#a\") -40 :zoom :mods \"Control\") (click (css \"#a\") :clicks 2)")
	touch = spec("(pointer-move (css \"#a\") :kind touch)")
	Step.for_host(pen, Macos).is_ok()
		and Step.for_host(steps, Macos).is_ok()
		and Step.for_host(touch, Macos).map_err(Scm.describe) == Err("1:18: pointer-move does not run on macos: a Mac has no touch screen: the macOS runner sends a mouse and a pen (:kind mouse|pen); the native runner runs :kind touch; put it in (only ...) for the other hosts")
		and Step.for_host(spec("(long-press (css \"#a\"))"), Macos).is_err()
		and Step.for_host(pen, Web).is_ok()
}

## Every runner but the DVUI engine driver reads pointer options (EV2, EV3, EV7, EV8); every
## runner but the macOS one and the DVUI engine driver the steps of a finger.
expect {
	spec = |body| Step.parse("(test \"p\" (steps ${body}))") ?? { name: "", setup: [], steps: [] }
	plain = spec("(click (css \"#a\"))")
	opted = spec("(click (css \"#a\") :kind touch)")
	long = spec("(long-press (css \"#a\"))")
	more = spec("(context-click (css \"#a\")) (pointer-cancel (css \"#a\")) (pointer-down (css \"#a\") :button middle) (pointer-up (css \"#a\"))")
	Step.for_host(plain, Web).is_ok()
		and Step.for_host(plain, Blitz).is_ok()
		and Step.for_host(opted, Native).is_ok()
		and Step.for_host(opted, Web).is_ok()
		and Step.for_host(opted, Blitz).is_ok()
		and Step.for_host(more, Web).is_ok()
		and Step.for_host(more, Blitz).is_ok()
		and Step.for_host(opted, Macos).is_err()
		and Step.for_host(spec("(click (css \"#a\") :kind pen)"), Macos).is_ok()
		and Step.for_host(long, Native).is_ok()
		and Step.for_host(long, Web).is_ok()
		and Step.for_host(long, Blitz).is_ok()
		and Step.for_host(opted, Dvui).map_err(Scm.describe) == Err("1:18: click does not run on dvui: the DVUI engine driver sends no pointer options (:button, :mods, :kind, :pressure, :clicks, :id, :zoom); the DVUI walk runs them; put it in (only ...) for the other hosts")
		and Step.for_host(opted, DvuiWalk).is_ok()
		and Step.for_host(long, DvuiWalk).is_ok()
		and Step.for_host(opted, Dvui).is_err()
		and Step.for_host(long, Dvui).is_err()
}

## The steps of the recording test host: the answer's default status, the held answer, a
## log check and an empty log; `folder` is a setup form; only the macOS runner reads them.
expect {
	steps = steps_of("(test \"h\" (steps (host-answer \"clipboard\" \"hello\") (host-answer \"io 181\" \"no\" :status 5) (host-answer \"clipboard\" \"\" :hold) (host-event \"quit\" \"\") (expect-host \"print page\") (expect-host)))")
	steps == [HostAnswer({ name: "clipboard", status: 200, text: "hello", hold: Bool.False }), HostAnswer({ name: "io 181", status: 5, text: "no", hold: Bool.False }), HostAnswer({ name: "clipboard", status: 200, text: "", hold: Bool.True }), HostEvent({ name: "quit", data: "" }), ExpectHost(Line("print page")), ExpectHost(Nothing)]
}

expect problem_of("(test \"t\" (steps (host-answer \"c\" \"x\" :hold)))") == "1:18: a held answer has no status and the text \"\""
expect problem_of("(test \"t\" (steps (host-answer \"c\" \"x\" :later)))") == "1:39: host-answer takes :status N and :hold, got :later"

expect {
	spec = Step.parse("(test \"f\" (setup (folder \"photos\" (\"a.png\" \"x\")) (folder \"none\")) (steps (expect-law)))") ?? { name: "", setup: [], steps: [] }
	spec.setup == [Folder({ name: "photos", files: [{ path: "a.png", text: "x" }] }), Folder({ name: "none", files: [] })]
}

expect problem_of("(test \"t\" (setup (folder \"p\" (\"../a\" \"x\"))) (steps (expect-law)))") == "1:18: a path in a folder is relative, with no \".\" or \"..\" part: \"../a\""

expect {
	spec = Step.parse("(test \"t\" (steps (host-event \"quit\" \"\")))") ?? { name: "", setup: [], steps: [] }
	Step.for_host(spec, Native).map_err(Scm.describe) == Err("1:18: host-event does not run on native: the recording test hosts of the macOS and Android runners read it; put it in (only ...) for the other hosts")
}

## The Android runner (WT-T5) is the Linux test host of the macOS runner with the Android engine
## root: it reads the macOS runner's steps and its own `only android` blocks.
expect Step.host_of("android") == Ok(Android) and Step.host_name(Android) == "android"

expect android_steps("(expect-visible (text \"0\")) (click (role button :name \"+\")) (expect-text (css \"text\") \"1\") (expect-law)") == Ok(4)

expect android_steps("(only android (host-answer \"share\" \"ok\")) (only macos (expect-appkit makeView 1 40))") == Ok(1)

## It refuses a finger, the AppKit counts, real time, the reactivity counters and key options.
expect android_steps("(click (css \"#a\") :kind touch)") == Err("1:18: click does not run on android: the Android test host sends a mouse and a pen only (:kind mouse|pen); the native runner runs :kind touch; put it in (only ...) for the other hosts")

expect android_steps("(long-press (css \"#a\"))") == Err("1:18: long-press does not run on android: the Android test host sends a mouse and a pen only, so it has no finger to hold; the native runner runs it; put it in (only ...) for the other hosts")

expect android_steps("(only android (expect-appkit makeView 1 40))") == Err("1:32: expect-appkit does not run on android: a count of AppKit views: the macOS runner reads it")

expect android_steps("(wait 10)") == Err("1:18: wait does not run on android: the Android test host does not read it; put it in (only ...) for the other hosts")

expect android_steps("(expect-react \"x\")") == Err("1:18: expect-react does not run on android: the Android test host reads no reactivity counters yet (RT1b: native, web, blitz, dvui and dvui-walk); put it in (only ...) for the other hosts")

expect android_steps("(press \"S\" :code \"KeyS\")").map_err(|e| e.starts_with("1:18: press does not run on android: the Android test host presses a chord")) == Err(Bool.True)

## An Android app is named with the view `android`; the other runners do not take it.
expect {
	parsed = Step.parse("(test \"a\" (setup (app \"m.roc\" android)) (steps (expect-law)))") ?? { name: "", setup: [], steps: [] }
	Step.app_for(parsed, Android) == Ok("m.roc") and Step.app_for(parsed, Macos).is_err() and Step.app_for(parsed, Native).is_err()
}

expect problem_of("(test \"a\" (setup (app \"m.roc\" android) (app \"n.roc\" android)) (steps (expect-law)))") == "1:40: app (android) is given more than once"

## The number of steps the Android runner reads in a spec of the steps `body`, or its refusal.
android_steps : Str -> Try(U64, Str)
android_steps = |body| {
	spec = Step.parse("(test \"a\" (steps ${body}))").map_err(|p| "does not parse: ${Scm.describe(p)}")?
	Step.for_host(spec, Android).map_ok(|ps| ps.len()).map_err(Scm.describe)
}

# MC-S19: the macOS runner reads a double click and the places a user selects in a list.
expect Step.macos_host(["select-rows", "#files", "0", "250"]) and Step.macos_host(["select-rows", "#files"])
expect !Step.macos_host(["select-rows", "#files", "x"])
expect Step.macos_host(["drag-row", "#files", "0", "3"]) and !Step.macos_host(["drag-row", "#files", "0"])
expect Step.macos_runs(DblClick({ by: Css("row"), nth: Unique }))

# ---------------------------------------------------------------- JSON values

json_space : List(U8), U64 -> U64
json_space = |bytes, at| {
	var $i = at
	while [' ', '\t', '\r', '\n'].contains(bytes.get($i) ?? 0) {
		$i = $i + 1
	}
	$i
}

# The end of the string that starts with the quote at `at`, after its last quote.
json_string_end : List(U8), U64 -> Try(U64, [NoJson])
json_string_end = |bytes, at| {
	var $i = at + 1
	while $i < bytes.len() {
		match bytes.get($i) {
			Ok('"') => return Ok($i + 1)
			Ok('\\') => {
				$i = $i + 2
			}
			_ => {
				$i = $i + 1
			}
		}
	}
	Err(NoJson)
}

# The canonical text of the value at `at`, and its end.
json_value : List(U8), U64 -> Try((Str, U64), [NoJson])
json_value = |bytes, at| {
	slice = |from, to| Str.from_utf8_lossy(bytes.drop_first(from).take_first(to - from))
	match bytes.get(at) {
		Ok('"') => {
			end = json_string_end(bytes, at)?
			Ok((slice(at, end), end))
		}
		Ok('{') => json_members(bytes, at, '}')
		Ok('[') => json_members(bytes, at, ']')
		Ok(_) => {
			var $end = at
			while $end < bytes.len() and ![',', ']', '}', ' ', '\t', '\r', '\n'].contains(bytes.get($end) ?? 0) {
				$end = $end + 1
			}
			if ($end == at) Err(NoJson) else Ok((slice(at, $end), $end))
		}
		Err(_) => Err(NoJson)
	}
}

# An array or an object (`close` is its last byte); the members of an object by their key.
json_members : List(U8), U64, U8 -> Try((Str, U64), [NoJson])
json_members = |bytes, at, close| {
	var $i = json_space(bytes, at + 1)
	var $items = []
	while bytes.get($i) != Ok(close) {
		key = if close == '}' {
			(quoted, end) = json_value(bytes, $i)?
			colon = json_space(bytes, end)
			if bytes.get(colon) != Ok(':') {
				return Err(NoJson)
			}
			$i = json_space(bytes, colon + 1)
			quoted
		} else {
			""
		}
		(value, end) = json_value(bytes, $i)?
		$items = $items.append(if (close == '}') "${key}:${value}" else value)
		$i = json_space(bytes, end)
		if bytes.get($i) == Ok(',') {
			$i = json_space(bytes, $i + 1)
		} else if bytes.get($i) != Ok(close) {
			return Err(NoJson)
		}
	}
	# A key is a quoted string, so the members sort by their keys.
	members = if (close == '}') $items.sort_with(json_order) else $items
	open = if (close == '}') "{" else "["
	Ok(("${open}${Str.join_with(members, ",")}${if (close == '}') "}" else "]"}", $i + 1))
}

json_order : Str, Str -> [Before, Same, After]
json_order = |a, b| {
	x = a.to_utf8()
	y = b.to_utf8()
	var $i = 0
	while $i < x.len() and $i < y.len() {
		p = x.get($i) ?? 0
		q = y.get($i) ?? 0
		if p != q {
			return if (p < q) Before else After
		}
		$i = $i + 1
	}
	if (x.len() < y.len()) Before else if (x.len() > y.len()) After else Same
}

# ---------------------------------------------------------------- the steps of JS effects

expect steps_of("(test \"s\" (steps (answer-js \"A.f\" ok \"1\") (answer-js \"A.f\" fail \"2\") (answer-js \"A.f\" throw \"x\") (answer-js \"A.f\" hold) (answer-js \"A.f\" handle)))") == [AnswerJs({ name: "A.f", answer: Reply("1") }), AnswerJs({ name: "A.f", answer: Fail("2") }), AnswerJs({ name: "A.f", answer: Throw("x") }), AnswerJs({ name: "A.f", answer: Hold }), AnswerJs({ name: "A.f", answer: Handle })]

expect steps_of("(test \"s\" (steps (emit-js \"A.s\" \"{}\") (emit-js \"A.s\" end) (emit-js \"A.s\" fail \"1\") (expect-js-call \"A.f\" 2 \"{}\") (expect-js-listening \"A.s\" 0) (emit-component \"Map\" \"ready\" \"1\")))") == [EmitJs({ name: "A.s", event: Value("{}") }), EmitJs({ name: "A.s", event: End }), EmitJs({ name: "A.s", event: Fail("1") }), ExpectJsCall({ name: "A.f", index: 2, json: "{}" }), ExpectJsListening({ name: "A.s", count: 0 }), EmitComponent({ component: "Map", name: "ready", json: "1" })]

expect Step.parse("(test \"s\" (steps (answer-js \"A.f\" maybe)))").map_err(Scm.describe) == Err("1:35: unknown answer maybe; expected ok, fail, throw, hold or handle")
expect Step.parse("(test \"s\" (steps (emit-js \"A.s\" stop)))").map_err(Scm.describe) == Err("1:33: unknown event stop; expected a JSON string, end or fail")

expect Step.same_json("{\"b\":[1,{\"d\":2,\"c\":\" x \"}],\"a\":true}", "{ \"a\" : true , \"b\" : [ 1, { \"c\": \" x \", \"d\": 2 } ] }")
expect !Step.same_json("{\"a\":1}", "{\"a\":2}") and !Step.same_json("[1,2]", "[2,1]") and !Step.same_json("{}", "{")
