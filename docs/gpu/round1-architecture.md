# GPU desktop Shpadoinkle, round 1: architecture (non-concurrency side)

Status: design, 2026-11-19. Base: branch `cfw-allocator` at `a6ee0b8` (working tree with `hostlib/alloc.zig` changes). Scope: core generalization, the desktop frontend package, the host retained tree, the platform layer, build, plan. Concurrency (how effects wait and run together) is designed elsewhere; this document only names the seam it needs (4.3).

All Roc in this document was checked with the real compiler (nightly `2026-11-18-a520eed`). The probes are in `.tmp/gpu-arch/` (gitignored):

| Probe | What it shows | Result |
|---|---|---|
| `.tmp/gpu-arch/ui/` | A desktop frontend package `Ui` over the **unchanged** core | `roc check`, `roc test`: pass |
| `.tmp/gpu-arch/tests/` (`Counter.roc`, `Todos.roc`, `Form.roc`) | The three example apps of section 2, driven by the **unchanged** `TestHost`: `fire_on("button#inc", ...)`, `lawful()`, `evals()`, `count("row.todo")` | 22 expects pass; an increment calls 1 hole |
| `.tmp/gpu-arch/counter_app.roc` | A `Ui` app with today's app header `app [Model, init!, view]` | `roc check`: pass |
| `.tmp/gpu-arch/core-next/` | Core with the proposed changes C1 (`Template` moved into core) and C2 (`Effect.Call`, `Ctx.call!`) | `roc check`, `roc test` (20 expects): pass |
| `.tmp/gpu-arch/pf-next/` | Today's block platform on `core-next` | `roc check`: pass. TodoMVC 235,125 B and counter 101,725 B, both equal before and after; `fetch` +110 B (the new `Call` arm) |
| `.tmp/gpu-arch/pf-native/`, `linkprobe/` | A native platform with `x64glibc: { inputs: [app], output: Archive }`; `roc build --target=x64glibc` gives `app.a`; `zig build-exe main.zig app.a -lc` links and runs | pass: the archive holds the app and builtins; it needs only `roc_alloc`, `roc_realloc`, `roc_dealloc`, `roc_dbg`, `roc_expect_failed`, `roc_crashed` (and the hosted functions the app reaches) |

## 0. Summary

| Question | Answer |
|---|---|
| How DOM-specific is core? | The **types** are not. `View(s)` is a tree of `El(Str tag, List(Attr(s)), children)`, holes return `Str`, events carry `Str` data, subscriptions are `Sub(Str kind, Str arg, handler)`. The DOM lives in conventions (hole kind meanings, event names), in one HTML rule in `View.el` (rows of a `table` go in a `tbody`), in the HTML printer that is the render law, and in the browser effects of `Ctx.Effect`. A non-DOM frontend works today with no core change: the probe proves it, `TestHost` included |
| Core changes | None required. Proposed: C1 move `Template.roc` (lowering) from the platform into core, so both platforms share one lowering and one op code table; C2 one generic effect `Effect.Call(U32, Str, Str, List(U8))` with `Ctx.call!`, so a platform adds effects without a core change (may be superseded by the concurrency design); C3 `View.node` (an element with no HTML rule); C4 doc changes; C5 (later) a `core.Event` module of the generic handler constructors that `Html` and `Ui` both re-export. App code does not change for any of them |
| Frontend | New package `packages/ui`, module `Ui`: widget tags (`window`, `column`, `row`, `stack`, `grid`, `scroll`, `label`, `button`, `text_input`, `checkbox`, `slider`, `select`, `image`), typed props encoded as strings (`Ui.pad(8)`, `Ui.width(Fill)`, `Ui.bg(Token("primary"))`), state styles (`Ui.hover(Ui.bg(...))`), themes as token tables, typed events (`on_toggle : (Bool, s -> s)`, `on_slide : (F64, s -> s)`), and the same `each`, `focus`, `show`, `switch` as `Html` |
| Host | The block engine of today's host (templates, blocks, cells, refresh, keyed reconcile with LIS, replies) is backend-neutral: only 11 call sites emit DOM ops. Extract it, and plug in a `Sink`: the wasm host keeps the op buffer for `runtime.js`; the desktop host applies the same calls to a retained node tree in Zig. Layout and paint run once per frame from dirty flags. The retained tree is the source of truth in both library styles: a retained-mode library mirrors it, an immediate-mode library gets a walk of it each frame |
| Platform | Same contract as the block platform (`init!`, `view`). Native build: the platform target is `x64glibc: { inputs: [app], output: Archive }`; `zig build` links the host executable (which owns `main`, the window loop and the GPU library) with the app archive. Verified to link. Later: a prebuilt host so `roc build` alone makes the executable. WASM later: either `Ui` on the DOM through the existing block platform (CSS flex mapping), or the GPU host on wasm32 with the library's web backend |
| Plan | 9 phases, each with a test. The first runnable milestone is a **headless** native host: real Roc app, real engine, retained tree, render law after each scripted event, no GPU (phase 3). The GPU library comes after the tree is proven |

## 1. Core: how DOM-specific is it, and what changes

### 1.1 Inventory

| Part | File | DOM-specific? | Detail |
|---|---|---|---|
| View IR | `packages/core/View.roc:10` | No (types); one HTML rule | `El(Str, ...)`: the tag is an open string. `View.el` puts table rows in a `tbody` (`View.roc:73`, `table_rows` `:134`): an HTML parser rule. A frontend that never uses the tag `table` never meets it, and a frontend can build `El(...)` directly (the `Ui` probe does) |
| Holes | `packages/core/Out.roc`, `Attr.roc:12` | Names only | `Hole(U8 kind, Str name, Out.Text(s))`. Kinds 11 attribute, 12 property, 13 boolean, 14 style. The function type is backend-neutral (a `Str`); the kinds are DOM words but map 1:1 to desktop needs: 11 property, 12 live widget state (the DOM property case: an input value the user edits), 13 flag, 14 style property |
| Events | `Attr.roc:22` | Names only | `On(Str event, U8 mode, Pure or With)`. The event data is a `Str`; the frontend parses it (`Html.key_event`, `Html.file_info`). Modes (up, quiet, shape) are about the update rule, not the DOM |
| Item handlers | `Attr.roc` (`RemoveIf`, `OnList`, `Select`) | No | Lifted by `each` |
| Structure | `View.roc` (`Each`, `EachBy`, `Show`, `Switch`, `Keyed`) | No | Slots and keyed lists are tree concepts |
| Subscriptions | `View.roc` (`Sub(Str, Str, Attr(s))`) | Names only | Kinds "every", "window", "key", "port", "url" are browser sources; the variant is open |
| Lifting | `packages/core/Lift.roc`, `Lens.roc` | No | Pure Roc over the IR |
| Static render (the meaning) | `View.roc:91` (`render`, `open_tag`, `close_tag`, `escape_text`, `is_void`) | HTML printer | It prints `<tag a="v">...</tag>`, joins kind-14 holes into `style`, prints kind 13 bare, and skips the close tag of 12 HTML void names. For a non-HTML tag vocabulary it is a canonical XML-like tree dump, which is all the render law needs. The probe: `View.render(Ui.column([Ui.pad(8), Ui.hover(Ui.bg(Token("primary")))], [Ui.text("hi")]), {})` is `<column pad="8" hover:bg="@primary">hi</column>` |
| Test backend | `packages/core/TestHost.roc` | No | Its live tree and printer follow `View`. Selectors are `tag.class#id` over the attributes named `class` and `id`, which `Ui.class` and `Ui.id` set. All 7 probe expects (counter, todos, form) pass on it unchanged |
| Effects | `packages/core/Ctx.roc:25` (`Effect`), `:16` (`say!` kinds) | Yes | `Http`, `HttpFile` (a browser file id), `Timer`, `Digest`, `DigestFile`, `Url`; `say!` kinds navigate, push URL, modal. A new platform effect needs a core change today (layers doc 3.2) |
| Tasks | `packages/core/Await.roc` | Mostly no | One primitive `wait!(kind, number, a, b, c)`. The kinds are browser waits; the shape is generic. The JSPI stack copy is in the wasm host, not in core |
| Lowering | `platforms/shpadoinkle/Template.roc` | No | A loop over the IR that boxes holes and handlers. It names nothing of the DOM. It lives in the platform only because the platform made the boxes |

Conclusion: a desktop backend reuses `View`, `Lift`, `Lens`, holes, scopes, keyed lists, the update rule (4.6 of the signals doc, which the host implements and `TestHost` models) and `TestHost` as they are. What a desktop backend cannot reuse today without copying is the lowering (in the platform) and the browser-only effect list.

### 1.2 Alternatives for generalizing the IR, and why not

| Option | Cost | Verdict |
|---|---|---|
| Element tag as an open string (today) plus a tag vocabulary per frontend | None | Keep. The host maps a tag string to a node kind one time, when it compiles a template, so the string costs nothing per update |
| `View(s, tag)` with a type parameter for the tag, or an opaque `Tag` | Every app type `View(Model)` changes; each lift instance grows | Rejected: breaks app code, no runtime gain |
| Typed props: a new hole variant per value type (`Out.Num`, `Out.Color`) | Each function type is one more lift path and box worker (signals doc 7.2: about 2.5 KB per `Attr` variant, more per function type) on every wasm app | Rejected. Values cross as strings; the frontend gives typed constructors (`Ui.width(Px(120))` writes `"120"`). The host parses a static value one time per template, and a hole value only after its cell changed |
| Typed event payloads in the IR | Same cost as above | Rejected. The frontend parses the event string (as `Html.key_event` does). On desktop the parse cost is noise |
| A configurable printer for the law (`render_with(printer)`) | Small | Not needed: the HTML printer is a valid canonical form for any vocabulary, given two rules for frontend authors: do not use the tag `table` (tbody rule) or the 12 HTML void names (`input`, `img`, ...) as tags. `Ui` uses `grid`, `text_input`, `image` |

### 1.3 Proposed core changes

| Id | Change | Files | Effect on the HTML frontend and block platform | Verified |
|---|---|---|---|---|
| C1 | Move `Template.roc` (lowering, `Template.Op`, `Template.Call`, op codes) into core | Add `packages/core/Template.roc` (the platform file with `import core.X` changed to `import X`); `packages/core/main.roc` exposes `Template`; `platforms/shpadoinkle/main.roc` changes `import Template` to `import core.Template`; delete `platforms/shpadoinkle/Template.roc` (its 6 expects move with it); regenerate the glue and check the hashed record names in `host.zig:38` (`CallArg`, ...) | None for apps. Byte sizes equal (TodoMVC 235,125, counter 101,725). The op code table then has one Roc owner, which the layers doc step 2 wanted | Yes (`core-next`, `pf-next`) |
| C2 | One generic effect: `Effect.Call(U32 kind, Str, Str, List(U8))` and `Ctx.call! : Ctx(s), U32, Str, Str, List(U8), (Ctx.Payload -> (s -> s)) => {}`. Kinds are numbered by each platform; a platform or frontend package wraps them in typed methods | `packages/core/Ctx.roc`; `platforms/shpadoinkle/main.roc` `ctx_for` gets one arm (`Call(_, _, _, _) => {}`, the web host has none) | `fetch` +110 B, apps without `send!` 0 B | Yes |
| C3 | `View.node : Str, List(Attr(s)), List(View(s)) -> View(s)`: an element with no HTML rule. Doc on `View.el`: the `tbody` rule is HTML | `packages/core/View.roc` | None (additive) | Shape only (`Ui` builds `El` directly today) |
| C4 | Docs: hole kinds as "11 property, 12 live state, 13 flag, 14 style"; `Sub` kinds and event names are a frontend and platform contract; `View.render` is the canonical tree print, HTML for `Html` views | `Attr.roc`, `View.roc`, `Out.roc` comments; signals doc 4.2 | None | n/a |
| C5 (later) | `core.Event`: the generic handler constructors that are in `Html` today and that `Ui` repeats: `on`, `on_with`, `on_at`, `on_shape`, `remove_if`, `on_list`, `select`, `on_await`. `Html` and `Ui` delegate to it | New `packages/core/Event.roc`; `packages/html/Html.roc` bodies call it | None for apps (same names in `Html`); measure sizes | No |

Not changed: `View` variants, `Attr` variants, `Out` function types, `Lift`, `Lens`, `TestHost`, `Await`, `packages/html/`. The block platform keeps working with C1 and C2 as shown by `pf-next` (type check of the platform and of TodoMVC with `--replace-dep`, and the size table above). Before merge: `zig build test`, `zig build e2e-shp`, and the full size table (22 apps).

C2 is the seam the concurrency designers may replace (4.3). If their design gives each effect its own typed primitive, C2 is dropped; the rest stands.

## 2. The frontend package `packages/ui`

### 2.1 Principles

| Principle | Consequence |
|---|---|
| Same IR, same combinators as `Html` | `Ui.each`, `Ui.focus`, `Ui.show`, `Ui.switch`, the write modes (`on_input_at` quiet, `on_submit_shape` shape, `on_click_remove`) mean the same as in `Html`. An `Html` developer knows `Ui` |
| Library-agnostic names | Tags and prop names describe what an app wants (a column with a gap), not what a library calls it. The host maps them. Any Zig library with boxes, text, buttons and text entry can render them |
| Typed in Roc, strings on the wire | `Ui.Size : [Px(U32), Fill, Fit, Grow(U32), Pct(U32)]`, `Ui.Color : [Rgb(U8, U8, U8), Rgba(..), Token(Str)]`; the constructor writes `"120"`, `"fill"`, `"grow:2"`, `"#ff0010ff"`, `"@primary"` |
| Interaction states are host state | `Ui.hover(p)`, `Ui.pressed(p)`, `Ui.focused(p)` prefix the prop name (`hover:bg`). The host applies them without a Roc call, as CSS `:hover`. The scroll offset, the caret, the selection, and hover are not in the model, as in the DOM |
| Live widget state | The value of a text input, a slider, a select is hole kind 12: the host writes it only when the value differs from the widget's own state, so typing does not move the caret |
| A window is a node | `Ui.window(props, children)`. A mounted window node is an open OS window; `Ui.show(\|m\| m.prefs_open, Ui.window(...))` opens and closes a second window. A root view that is not a window gets a default one |
| Themes are token tables | `Ui.theme(t)` or `Ui.theme_of(\|m\| ...)` on a window gives `name=#rrggbbaa;...`. Colors written `Token("primary")` resolve in the host; a theme switch is one hole, and the host restyles only token-colored nodes |

### 2.2 Vocabulary

| Group | Function | Tag or prop | Event data |
|---|---|---|---|
| Windows | `window(props, children)`, `title`, `title_of`, `size(w, h)`, `theme`, `theme_of`, `on_close` | `window`; `title`, `size`, `theme` | `close`: "" |
| Containers | `column`, `row`, `stack` (z order), `grid(cols, ...)`, `scroll(axis, ...)`, `spacer({})` | `column`, `row`, `stack`, `grid` (`cols`), `scroll` (`axis` x, y, xy), `spacer` | |
| Layout | `width(Size)`, `height(Size)`, `width_of`, `pad(px)`, `pad_xy(x, y)`, `gap(px)`, `align(Start\|Center\|End\|Stretch)`, `justify(Start\|Center\|End\|Between\|Around)` | `width`, `height`, `pad`, `gap`, `align`, `justify` | |
| Text | `text`, `text_of`, `label(props, children)`, `font(family)`, `font_size(px)`, `weight(Regular\|Medium\|Bold)`, `wrap(NoWrap\|Words\|Chars)` | `label`; text nodes take the font props of the nearest ancestor that has them (inheritance, as in CSS) | |
| Inputs | `button`, `text_input`, `checkbox`, `slider(lo, hi, ...)`, `select(props, options)`, `option(key, caption)`, `image(src, ...)` | same names | |
| Input state | `value_of` (kind 12), `number_of` (12), `selected_of` (12), `checked_of` (13), `disabled_of` (13), `placeholder` | `value`, `selected`, `checked`, `disabled` | |
| Style | `bg`, `bg_of`, `fg`, `border(px, color)`, `radius(px)`, `shadow(x, y, blur, color)`, `class`, `class_of`, `id`; `hover(p)`, `pressed(p)`, `focused(p)` | `bg`, `fg`, `border`, `radius`, `shadow`, `class`, `id`, `hover:*`, `pressed:*`, `focused:*` | |
| Events | `on_click`, `on_click_with` (Ctx), `on_click_shape`, `on_click_remove`, `on_input`, `on_input_at` (quiet), `on_submit`, `on_submit_shape`, `on_toggle : (Bool, s -> s)`, `on_slide : (F64, s -> s)`, `on_pick : (Str, s -> s)`, `on_pointer_down : (PointerEvent, s -> s)` | `click`, `input`, `submit`, `change`, `pointerdown` | input: the new text; change: `"true"`/`"false"`, a number, an option key; pointer: `x\ty\tbutton` |
| Structure | `each`, `focus`, `show`, `switch` (and `each_sel`, `focus_keyed`, `each_shared`, `focus_shared` as in `Html`) | slots | |
| Subscriptions | `every(ms, k)`, `on_key_down(k)` (`KeyEvent`, the `Html` format), `on_resize(k)` | `Sub("every")`, `Sub("key")`, `Sub("window", "resize")` | `w\th` |

The full module is `.tmp/gpu-arch/ui/Ui.roc` (about 400 lines). It imports `core.View`, `core.Attr`, `core.Lift`, `core.Lens`, `core.Ctx` and nothing of `Html`. Representative definitions:

```roc
Ui :: [].{
	Size : [Px(U32), Fill, Fit, Grow(U32), Pct(U32)]
	Color : [Rgb(U8, U8, U8), Rgba(U8, U8, U8, U8), Token(Str)]
	Theme : List((Str, Ui.Color))

	column : List(Attr(s)), List(View(s)) -> View(s)
	column = |props, children| El("column", props, children)

	text_input : List(Attr(s)) -> View(s)
	text_input = |props| El("text_input", props, [])

	width : Ui.Size -> Attr(s)
	width = |sz| Static("width", size_str(sz))

	bg_of : (s -> Ui.Color) -> Attr(s)
	bg_of = |f| Hole(11, "bg", View.str_fn(|s| color_str(f(s))))

	value_of : (s -> Str) -> Attr(s)
	value_of = |f| Hole(12, "value", View.str_fn(f))

	checked_of : (s -> Bool) -> Attr(s)
	checked_of = |f| Hole(13, "checked", View.flag_fn(f))

	hover : Attr(s) -> Attr(s)
	hover = |p| state_prop("hover", p)

	on_toggle : (Bool, s -> s) -> Attr(s)
	on_toggle = |k| On("change", 0, Pure(|s, _, _, ev| k(ev == "true", s)))

	on_input_at : Lens(s, a), (Str, a -> a) -> Attr(s)
	on_input_at = |lens, k| On("input", 2, Pure(|s, _, _, ev| lens.modify(s, |a| k(ev, a))))

	each : Lens(s, List(a)), (a -> Str), View(a) -> View(s)
	each = |lens, key, item| Lift.each(lens, key, item)
}

state_prop : Str, Attr(s) -> Attr(s)
state_prop = |state, p|
	match p {
		Static(n, v) => Static("${state}:${n}", v)
		Hole(k, n, f) => Hole(k, "${state}:${n}", f)
		other => other
	}
```

### 2.3 Counter (checked: `.tmp/gpu-arch/counter_app.roc`, `tests/Counter.roc`)

```roc
app [Model, init!, view] {
	pf: platform "../../platforms/gpu/main.roc",
	core: "../../packages/core/main.roc",
	ui: "../../packages/ui/main.roc",
}

import ui.Ui
import core.View
import core.Ctx

Model : { count : I64 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { count: 0 }

view : View(Model)
view =
	Ui.window(
		[Ui.title("Counter"), Ui.size(320, 200)],
		[
			Ui.row(
				[Ui.pad(16), Ui.gap(8), Ui.align(Center)],
				[
					Ui.button([Ui.id("dec"), Ui.on_click(|m| { count: m.count - 1 })], [Ui.text("-")]),
					Ui.label([Ui.font_size(24), Ui.weight(Bold)], [Ui.text_of(|m| m.count.to_str())]),
					Ui.button([Ui.id("inc"), Ui.on_click(|m| { count: m.count + 1 })], [Ui.text("+")]),
				],
			),
		],
	)
```

The test (passes on today's `TestHost`):

```roc
expect {
	h0 = TestHost.start(Counter.view, { count: 0 })
	h1 = h0.fire_on("button#inc", 0, "click", "").fire_on("button#inc", 0, "click", "").fire_on("button#dec", 0, "click", "")
	h1.model() == { count: 1 } and h1.lawful() and h1.evals() == 1
}
```

`TestHost.html` of `{ count: 3 }` is `<window title="Counter" size="320 200"><row pad="16" gap="8" align="center"><button id="dec">-</button><label font_size="24" weight="700">3</label><button id="inc">+</button></row></window>`: the canonical form the native host dumps for its law check (3.6).

### 2.4 Todo list (checked: `tests/Todos.roc`)

```roc
Todo : { id : Str, title : Str, done : Bool }

Model : { todos : List(Todo), draft : Str, next_id : U64, dark : Bool }

view : View(Model)
view =
	Ui.window(
		[Ui.title_of(|m| "Todos (${left(m).to_str()})"), Ui.size(480, 640), Ui.theme_of(|m| if m.dark dark else light)],
		[
			Ui.column(
				[Ui.pad(16), Ui.gap(8), Ui.bg(Token("surface"))],
				[
					Ui.row(
						[Ui.gap(8)],
						[
							Ui.text_input(
								[
									Ui.id("new"),
									Ui.width(Fill),
									Ui.placeholder("What needs to be done?"),
									Ui.value_of(|m| m.draft),
									# Typing changes no list: the items do not refresh.
									Ui.on_input_at(draft_lens, |v, _| v),
									# Adding keeps the other items: only the new one mounts.
									Ui.on_submit_shape(|_, m| add(m)),
								],
							),
							Ui.button([Ui.id("theme"), Ui.on_click(|m| { ..m, dark: !m.dark })], [Ui.text("Theme")]),
						],
					),
					Ui.scroll(Vertical, [Ui.height(Fill)], [Ui.column([Ui.gap(4)], [Ui.each(todos_lens, |t| t.id, item)])]),
					Ui.label([Ui.fg(Token("muted"))], [Ui.text_of(|m| "${left(m).to_str()} left")]),
				],
			),
		],
	)

light : Ui.Theme
light = [("surface", Rgb(255, 255, 255)), ("text", Rgb(20, 20, 20)), ("muted", Rgb(120, 120, 120)), ("primary", Rgb(40, 100, 220))]

dark : Ui.Theme
dark = [("surface", Rgb(24, 24, 28)), ("text", Rgb(230, 230, 230)), ("muted", Rgb(140, 140, 140)), ("primary", Rgb(90, 150, 255))]

item : View(Todo)
item =
	Ui.row(
		[Ui.class("todo"), Ui.gap(8), Ui.align(Center), Ui.pad_xy(8, 4), Ui.radius(4), Ui.hover(Ui.bg(Token("primary")))],
		[
			Ui.checkbox([Ui.checked_of(|t| t.done), Ui.on_toggle(|b, t| { ..t, done: b })], []),
			Ui.label([Ui.width(Fill), Ui.wrap(Words)], [Ui.text_of(|t| t.title)]),
			Ui.button([Ui.class("remove"), Ui.on_click_remove({})], [Ui.text("x")]),
		],
	)

todos_lens : Lens(Model, List(Todo))
todos_lens = Lens.new(|m| m.todos, |m, f| { ..m, todos: f(m.todos) })

draft_lens : Lens(Model, Str)
draft_lens = Lens.new(|m| m.draft, |m, f| { ..m, draft: f(m.draft) })

left : Model -> U64
left = |m| m.todos.keep_if(|t| !t.done).len()

add : Model -> Model
add = |m| {
	title = m.draft.trim()
	if title.is_empty() {
		m
	} else {
		{ ..m, todos: m.todos.append({ id: "t${m.next_id.to_str()}", title, done: Bool.False }), draft: "", next_id: m.next_id + 1 }
	}
}
```

Tests in the probe: add two todos by `input` and `submit` events, toggle one in an item (`fire_on("row.todo checkbox", 0, "change", "true")`), remove one; each checks `lawful()` and the item count.

### 2.5 Form with an effect (checked: `tests/Form.roc`)

```roc
Model : { name : Str, email : Str, age : F64, country : Str, agree : Bool, status : Str }

view : View(Model)
view =
	Ui.window(
		[Ui.title("Sign up"), Ui.size(420, 520)],
		[
			Ui.column(
				[Ui.pad(24), Ui.gap(12), Ui.width(Px(360))],
				[
					field("Name", Ui.text_input([Ui.id("name"), Ui.value_of(|m| m.name), Ui.on_input(|v, m| { ..m, name: v })])),
					field("Email", Ui.text_input([Ui.id("email"), Ui.value_of(|m| m.email), Ui.on_input(|v, m| { ..m, email: v })])),
					Ui.show(|m| m.email != "" and !valid_email(m.email), Ui.label([Ui.class("error"), Ui.fg(Rgb(200, 30, 30))], [Ui.text("Not an email")])),
					field(
						"Age",
						Ui.row(
							[Ui.gap(8), Ui.align(Center)],
							[
								Ui.slider(18, 99, [Ui.id("age"), Ui.width(Fill), Ui.number_of(|m| m.age), Ui.on_slide(|v, m| { ..m, age: v })]),
								Ui.text_of(|m| m.age.to_str()),
							],
						),
					),
					field(
						"Country",
						Ui.select(
							[Ui.id("country"), Ui.selected_of(|m| m.country), Ui.on_pick(|k, m| { ..m, country: k })],
							[Ui.option("ua", "Ukraine"), Ui.option("pt", "Portugal"), Ui.option("ge", "Georgia")],
						),
					),
					Ui.checkbox([Ui.id("agree"), Ui.checked_of(|m| m.agree), Ui.on_toggle(|b, m| { ..m, agree: b })], [Ui.text("I agree")]),
					Ui.button(
						[
							Ui.id("submit"),
							Ui.bg(Token("primary")),
							Ui.radius(6),
							Ui.pressed(Ui.bg(Token("primary_dark"))),
							Ui.disabled_of(|m| !valid(m)),
							Ui.on_click_with(submit!),
						],
						[Ui.text("Sign up")],
					),
					Ui.text_of(|m| m.status),
				],
			),
		],
	)

field : Str, View(Model) -> View(Model)
field = |caption, input| Ui.column([Ui.gap(4)], [Ui.label([Ui.font_size(12), Ui.weight(Medium)], [Ui.text(caption)]), input])

valid_email : Str -> Bool
valid_email = |e| e.contains("@") and e.contains(".")

valid : Model -> Bool
valid = |m| m.name.trim() != "" and valid_email(m.email) and m.agree

# The request goes out; its reply writes the status later.
submit! : Model, Ctx(Model) => Model
submit! = |m, ctx| {
	body = "{\"name\":\"${m.name}\",\"email\":\"${m.email}\",\"country\":\"${m.country}\"}"
	ctx.post!(
		"https://example.com/signup",
		body.to_utf8(),
		|r|
			|s|
				match r {
					Ok(resp) => { ..s, status: "sent: ${resp.status.to_str()}" }
					Err(_) => { ..s, status: "network error" }
				},
	)
	{ ..m, status: "sending" }
}
```

The effect uses today's `Ctx.post!`; on desktop the platform implements `Host.http!` natively (4.3). Whatever the concurrency design gives (`Await`, a new primitive), the view side does not change.

## 3. The host: a retained node tree in Zig

### 3.1 What is reused from the block host

The block host is two things in one file: an **engine** (template table, blocks with handles and generations, cells, refresh by scope and write kind, keyed reconcile with LIS, `switch` cache, reply table, debug checks) and a **DOM sink** (the op buffer that `runtime.js` applies). The sink is small: `host.zig` has 11 `ops.op(...)` call sites (TEMPLATE, CLONE, TEXT, ATTR, PROP, BOOL, ON, MOVE, REMOVE, SUB, UNSUB; `platforms/shpadoinkle/host/ops.zig`). The other wasm-isms are the hostlib memory model (`hostlib/mem.zig` reads `RocStr` at wasm32 offsets, `hostlib/alloc.zig` grows wasm pages), the JSPI task stack copy (`host.zig:983` to `:1110`), the exports, and the debug capture check that walks the wasm heap.

Proposal: split the engine from the sink.

```
hostlib/engine/            (new, from platforms/shpadoinkle/host/host.zig)
  engine.zig    Engine(comptime Sink, comptime Roc): templates, blocks, cells, refresh,
                reconcile (keyed.zig), switch cache, replies, dispatch/fire/reply entry points
  compile.zig   Compiler(Op, S, F, strOf, Emit): one walk of the ops; Emit = Html or Tree
  keyed.zig     unchanged
platforms/shpadoinkle/host/host.zig   Engine(OpsSink, WasmRoc) + exports + JSPI tasks
platforms/gpu/host/                   Engine(TreeSink, NativeRoc) + window loop + library adapter
```

`Sink` interface (comptime duck type, no vtable on the hot path):

| Method | Today's op | Retained tree |
|---|---|---|
| `template(ti, *const Template)` | TEMPLATE | keep the prototype list (3.2) |
| `clone(ti, base, before) -> void` | CLONE | allocate the nodes of the template, link them before node `before` |
| `text(h, bytes)` | TEXT | set the text of node `h`; mark measure-dirty |
| `prop(h, kind, name, bytes)` | ATTR, PROP, BOOL (and the style join) | parse into the node style by name (3.3); mark the dirty class of the prop |
| `on(h, event, block, handler)` | ON | add to the node's handler list |
| `move(first, last, before)` | MOVE | splice the sibling range |
| `remove(first, last)` | REMOVE | unlink and free the range |
| `sub(block, si, kind, arg)`, `unsub(block, si)` | SUB, UNSUB | start or stop a source (timer, key filter, window event, stdin, socket) |

`Roc` interface: how the engine calls boxed functions (`callErased`) and makes `RocStr` and lists. The wasm version keeps hostlib; the native version uses the generated glue types for 64-bit (`RocStr` is 24 bytes) and `std.heap.c_allocator` (or a size-class allocator) for `roc_alloc`.

A first version of the GPU host can fork `host.zig` instead (faster, no risk for the web host); the plan (5) extracts after the fork works, behind the full web test suite.

### 3.2 Templates as node prototypes

`compile.zig` already walks the flat ops and records refs, holes, handlers, slots and subs. Today it also writes an HTML string, merges adjacent static texts, and puts an empty comment at each slot and text hole. For the tree, `Emit = Tree` writes instead:

```zig
const Proto = struct {
    kind: Kind,          // from the tag, one time: window, column, row, stack, grid, scroll,
                         // spacer, label, text, button, text_input, checkbox, slider,
                         // select, option, image, anchor; unknown tag -> .box (check host: a broken-promise line)
    parent: u16,         // index in the template, NONE for a top node
    nkids: u16,
    style: StyleId,      // static props, parsed one time (3.3)
    text: []const u8,    // static text
};
// A ref is an index into the protos (not a DOM path). A slot or a text hole gets an
// `anchor` proto: a zero-size node that layout skips, as the empty comment in the DOM.
```

Clone is a copy of `protos.len` nodes into the node pool, with links rebuilt from `parent`. A block's range (`first`, `last`, `lead`) is the same idea as in the DOM: a run of siblings.

### 3.3 The node tree

```zig
const NodeId = u32; // index + generation, as block handles (host.zig:193)

const Node = struct {
    kind: Kind,
    parent: NodeId, first: NodeId, last: NodeId, prev: NodeId, next: NodeId, // O(1) splice
    style: Style,          // resolved: static proto style, then hole values, then state props
    text: []u8,            // text nodes; owned bytes, as cells (no Roc lifetimes in the host)
    state: WidgetState,    // host state: hover, pressed, focus, caret, selection, edit buffer,
                           // slider value, scroll offset, open select
    handlers: HandlerSpan, // (event sref, block handle, handler index) list
    rect: Rect,            // layout result, window coordinates
    dirty: packed struct { measure: bool, layout: bool, paint: bool, style: bool },
    lib_id: u64,           // stable id for the library (immediate-mode widget id, retained widget handle)
};

const Style = struct {
    width: Size, height: Size, pad: Edges, gap: f32, align: Align, justify: Justify,
    cols: u16, axis: Axis,
    bg: ColorRef, fg: ColorRef, border: Border, radius: f32, shadow: Shadow,
    font: FontRef, font_size: f32, weight: u16, wrap: Wrap,
    states: StateProps,    // hover:*, pressed:*, focused:* overrides
    value: []u8, checked: bool, disabled: bool, min: f64, max: f64, // widget props
};
```

Prop names map to a fixed table `name -> { field, parse, class }`, built at comptime. Class says what a change dirties:

| Class | Props | Dirty |
|---|---|---|
| measure | `width`, `height`, `pad`, `gap`, `font*`, `wrap`, text, children added, removed or moved | the node's measure flag, up to the nearest layout boundary (a node with both sizes fixed, or a `scroll`) |
| paint | `bg`, `fg`, `border` color, `radius`, `shadow`, state props, `theme` tokens | the node's paint flag only |
| state | `value`, `selected`, `checked` (kind 12, 13) | written to `WidgetState` only when different from it; paint flag |
| window | `title`, `size`, `theme` | the OS window; `theme` re-resolves token colors in that window |

### 3.4 Patches, layout and frames

```
OS events, replies, timer fires  --(main thread, one queue)-->  engine.dispatch / fire / reply
  -> Roc handler gives the new model (in place)                 (engine, unchanged)
  -> refresh by the update rule -> Sink calls                   (TreeSink: node writes, dirty flags)
end of the batch (all pending events of this frame)
  -> layout: from each dirty root down, two passes: fit sizes bottom-up, then grow and place top-down
  -> paint: retained library: push changed nodes; immediate library: walk the whole tree (3.7)
  -> present; sleep until the next event (no frame when nothing is dirty and no animation runs)
```

| Choice | Reason |
|---|---|
| One refresh per handler (engine as today), one layout and one paint per frame | Many events in one frame (typing fast, a burst of replies) cost one layout |
| Measure dirty stops at a layout boundary | A text change in a fixed-size row does not relayout the window (Flutter's relayout boundary) |
| Layout engine of our own (flex subset: `row`/`column` with fit, fill, grow, pad, gap, align, justify; `stack`; `grid` with equal columns; `scroll` gives its child infinite main-axis space) when the library has none, or the library's layout when it has one (3.7) | The `Ui` props are a flexbox subset on purpose. A Clay-style two-pass algorithm is a few hundred lines of Zig |
| Text measure by the library's font engine, cached by (text, font, size, width) | Shaping is the costly part of layout |

### 3.5 Events back to handlers

| Step | Detail |
|---|---|
| Hit test | Pointer position to the topmost node: reverse child order within a parent, `stack` order, scroll offsets and clips. With an immediate library, its own hit test answers (it knows the widget under the pointer); the node id comes back as `lib_id` |
| Host-only states | Pointer enter and leave set `hover`; down sets `pressed`; focus moves on click and Tab (tree order over focusable kinds). Each only marks paint dirty. No Roc call |
| Synthesized events | `click`: down and up on the same node. `input`: after the host edits the buffer of a `text_input` (insert, delete, paste, IME commit), with the whole new text. `submit`: Enter in a `text_input`. `change`: checkbox toggle (`true`/`false`), slider drag (the number), select pick (the option key). `close`: the OS close button of a window |
| Routing | As `runtime.js` `onEvent`: the nearest node with a handler for the event, then its ancestors (bubbling), each `(block, handler)` through `engine.dispatch(block, handler, data)`. The engine finds the env and the write origin from the block, so keyed moves are already handled |
| Keyboard subscriptions | `Sub("key", ...)` filters on the window of its node; the data format is `Html`'s (`key\tcode\tflags`) |
| Window with no `on_close` | The last window closing exits the app; another window closes and its node stays mounted but hidden only if the app has no handler: a check-mode line says so |

Keyed list moves: the engine's reconcile already gives `MOVE(first, last, before)` over block ranges; the tree splices the sibling range in O(1) with the doubly linked siblings, and marks the parent measure-dirty. Focus, caret and hover live in the nodes, so they move with the item (the DOM gives the focus back after a MOVE, `runtime.js:252`; the tree needs nothing).

### 3.6 Render law and checks on desktop

The native check host dumps its tree in the canonical form of `View.render` (tags, attributes in template order, kind 13 bare, kind 14 joined, text escaped) and compares it with `roc_render` after each update, as `runtime.js` does in the browser. Host-only state is not in the dump (as `:hover` is not in the DOM's attributes). Kept from the block host: unique keys (`dbgKeys`), quiet and shape promise verification (`verify`), `focus_keyed` disjointness. New check lines: an unknown tag or prop name, a prop value that does not parse. The model capture check (`dbgCapture`) walks the wasm heap; on native it needs the allocator's block headers and is ported last.

### 3.7 Immediate-mode versus retained-mode library

The retained tree above is the source of truth in both cases. Only the last step differs.

| Concern | Retained-mode library | Immediate-mode library (DVUI style) |
|---|---|---|
| Patch | Sink calls are mirrored: create, set props, insert, move, remove a library widget | Nothing to mirror; the tree is the retained state |
| Frame | The library renders its own tree | The host walks the tree each frame and calls the library per node (`box`, `label`, `button`, `textEntry`), with `lib_id` as the widget id so the library's per-id state (animations, caret) is stable across frames and keyed moves |
| Layout | Library's layout or ours, set by props | Usually the library's (its box options take our layout props) |
| Events | Library callbacks give the widget, we map to the node | The walk reads results ("clicked", "text changed"); they go into a queue. Roc handlers run **after** the walk, never during it, because a handler mutates the tree. The library then asks for one more frame to show the new state |
| Cost of a frame | Proportional to the change | Proportional to the visible tree (fine for app UIs; cull by scroll clip) |
| Text input | Library widget state; the host reads the value on change | Library per-id state; we pass `value` only when the kind-12 cell changed |
| Risk | Two trees to keep equal | One frame of latency per handler; the library's widget set limits ours |

## 4. Platform layer

### 4.1 Contract and entry points

The same contract as the block platform, so an app moves between them by its header and its frontend:

```roc
platform ""
	requires {
		[Model : model] for init! : Str, Ctx(Model) => Model,
		view : View(Model)
	}
	exposes []
	packages {
		law: "./law/check/main.roc",
		core: "../../packages/core/main.roc",
	}
	provides {
		"roc_init": init_for_host!,      # Str => Box(Model): the command-line arguments, one per line
		"roc_view": view_for_host,       # {} -> Template(Model), core.Template (C1)
		"roc_render": render_for_host,   # Box(Model) -> Str, the law ("" in a release build)
		"roc_drop_str": drop_str_for_host,
		"roc_drop_keys": drop_keys_for_host,
		"roc_drop_model": drop_model_for_host,
		"roc_drop_hole": drop_hole_for_host,
		# plus what the concurrency design needs (for example a task runner entry)
	}
	hosted {
		"roc_http": Host.http!,
		"roc_timer": Host.timer!,
		"roc_cancel": Host.cancel!,
		"roc_log": Host.log!,
		"roc_call": Host.call!,          # Effect.Call (C2): stdio, clipboard, window, files
		"roc_say": Host.say!,            # effects with no reply, by kind
		# plus the concurrency primitives (wait!, task!, socket ops)
	}
	targets: {
		inputs_dir: "targets/",
		x64glibc: { inputs: [app], output: Archive },
		arm64glibc: { inputs: [app], output: Archive },
	}
```

`main.roc` is the block platform's `main.roc` with the browser effects replaced (`ctx_for` maps `Url` to "" and `say!` kinds navigate, push URL and modal to a log line). `Template` comes from core (C1), so the lowering is shared.

### 4.2 Windows

| Topic | Design |
|---|---|
| Creation | A mounted `window` node is an OS window. Props: `title` (static or hole), `size` (initial; kind 12 if a hole, so a user resize is not undone), later `min_size`, `resizable`, `decorated`, `position` |
| Many windows | Allowed from the start in the tree: windows at the root, or in `show`, `switch`, `each` at the root (an `each` of document windows). The host gives each its GPU surface. Phase 8 enables more than one |
| Root that is not a window | Wrapped in a default window titled by the executable name |
| Resize | Layout of that window only; `Ui.on_resize` subscription for apps that care |
| HiDPI | Props are logical pixels; the host scales by the window's content scale |
| Fonts | A default font (system via fontconfig, or bundled); `Ui.font("Inter")` names a family the host found or loaded (a later `font_face(name, path)` prop on the window) |
| Images | `src` is a path relative to the executable, loaded and decoded off the main thread; a placeholder box until ready; the image size is a measure input |

### 4.3 Effects and the concurrency seam

What the host side guarantees, whatever the concurrency design:

| Rule | Reason |
|---|---|
| Roc runs on the main (UI) thread only | The model box must stay unique so writes stay in place, and the host has no lock around Roc values; one Roc thread keeps refcounts and the reply table simple |
| I/O runs elsewhere (threads, an event loop, io_uring); a completion is bytes plus a reply id, posted to the main-thread queue, which wakes the window loop | The window loop owns the frame; a reply is applied between frames, then one refresh (as `reply_http` today) |
| A reply keeps today's form: block handle plus boxed reply, dropped when the block is gone (`takeReply`, `liveBlock`) | A reply of a removed item goes nowhere; a moved item still gets it |
| Long-lived sources are view nodes where possible: `Sub("every")`, `Sub("key")`, `Sub("window", "resize")`; candidates for the concurrency designers: `Sub("stdin", "")` (one event per line), a socket as a `Sub("ws", url)` whose lifetime is its block | Start and stop with the block (signals doc 5.2), no handle bookkeeping in the model |
| Tasks that wait (today `Await`, JSPI stack copy on wasm) | On native a waiting task needs its own stack (fibers) or a state machine; the engine only needs "a task finished with a write `s -> s` for block B" |

What the frontend side needs from the concurrency API: (1) handlers with a capability (`on_click_with(|m, ctx| ...)` or its successor) that start work and give replies typed `X -> (s -> s)`; (2) a way to keep work alive across events (a socket) that either is a view node or a handle stored in the model; (3) the host-side reply path above. The `Ui` package passes `Ctx(s)` through and needs nothing else.

Stdio, HTTP and websockets attach as hosted functions behind those primitives: `roc_http` with a native client (TLS from the platform), stdio and clipboard through `roc_call` kinds (C2), roc-websocket as an adapter package over the platform's socket primitive (the `Ws.Core` record), as `roc-basic-cli-websocket` does for basic-cli.

### 4.4 Build integration

How Roc links native platforms today (`roc build --help`, `src/cli/linker.zig`, basic-cli's header): a target lists host artifacts plus `app`; Roc links with its own lld and no system toolchain: `x64musl` is static (`crt1.o`, `libhost.a`, `app`, `libc.a`), `x64glibc` is dynamic with `/lib64/ld-linux-x86-64.so.2`. A GPU host needs system libraries at run time (Vulkan or GL loader, Wayland or X11, xkbcommon, fontconfig); a static musl executable cannot `dlopen` them. So:

| Path | How | When |
|---|---|---|
| A: archive plus Zig link (chosen first) | Platform target `x64glibc: { inputs: [app], output: Archive }`. `roc build --target=x64glibc --output=app.a app.roc` gives the app and builtins in one archive. `zig build` links the host executable (it owns `main`, the window loop, the GPU library, `roc_alloc` and the hosted symbols) with `app.a` and libc; the library links or `dlopen`s the system libraries as it does for any Zig app. **Verified**: `.tmp/gpu-arch/linkprobe` | Development, CI, phases 0 to 8 |
| B: prebuilt host, `roc build` alone | The platform ships `targets/x64glibc/` with `Scrt1.o`, `libhost.a` (engine plus library, statically) and stub `.so` files for libc (`libc.so.6`, `libm.so.6`); system libraries are `dlopen`ed at run time (as SDL and GLFW do for Wayland and X11). `output: Exe` | Release (phase 9). Needs a probe: Roc's glibc link with `.so` inputs |
| C: app as a shared library | `output: Shared`; the host executable `dlopen`s `app.so` | Possible hot reload later; not now |

`build.zig` additions (sketch, Zig 0.17):

```zig
// GPU desktop apps (platforms/gpu, packages/ui): roc builds the app archive,
// zig links the native host executable with it.
const native = b.resolveTargetQuery(.{ .cpu_arch = .x86_64, .os_tag = .linux, .abi = .gnu });
const gpu_step = b.step("gpu-apps", "Build examples/gpu/* to native executables");
for (rocFiles(b, "examples/gpu")) |name| {
    const stem = name[0 .. name.len - ".roc".len];
    const roc_ar = b.addSystemCommand(&.{ roc, "build", "--target=x64glibc", b.fmt("--opt={s}", .{opt}), "--no-cache" });
    const app_a = roc_ar.addPrefixedOutputFileArg("--output=", "app.a");
    roc_ar.addFileArg(b.path(b.fmt("examples/gpu/{s}", .{name})));
    const host = b.createModule(.{
        .root_source_file = b.path("platforms/gpu/host/main.zig"),
        .target = native,
        .optimize = .ReleaseSafe,
        .link_libc = true,
    });
    host.addImport("engine", engine_native);          // hostlib/engine for 64-bit
    host.addImport("uilib", uilib_dep.module("..."));  // the chosen library (build.zig.zon, lazy)
    host.addObjectFile(app_a);
    const exe = b.addExecutable(.{ .name = stem, .root_module = host });
    gpu_step.dependOn(&b.addInstallArtifact(exe, .{ .dest_dir = .{ .override = .{ .custom = b.fmt("gpu/{s}", .{opt}) } } }).step);
}
// gpu-test: the headless host (no window, no GPU) runs each app with a script of
// events, checks the law after each, with a step limit and a timeout.
```

Options: `-Dgpu-headless` (no library, for CI and phase 3), `-Dgpu-check` (law and debug checks, default on in tests). The library is a lazy dependency so the web-only build does not fetch it. Every command runs under the machine's memory cap (`docs/gpu/BRIEF.md`).

### 4.5 WASM later

| Option | Work | Result |
|---|---|---|
| `Ui` on the DOM through today's block platform | `runtime.js` (or `compile.zig`'s HTML emit) maps `Ui` tags to elements (`column` to `div` with `display:flex;flex-direction:column`, `text_input` to `input`, `slider` to `input type=range`) and props to CSS (`pad` to `padding`, `@token` to CSS variables of the theme) | Cheapest; native text input and accessibility for free. The view and the tests are the same |
| The GPU host on wasm32 | The engine is already wasm-ready (it is today's host); the tree sink and layout compile as they are; the library needs a WebGPU or WebGL backend and a JS shim for input and the canvas | Pixel-identical to desktop; larger download; text input and IME on a canvas are hard |

## 5. Implementation plan

Each phase ends with its test passing, plus `zig build test` and `zig build e2e-shp` for any phase that touches shared code, and the size table for any change to core.

| Phase | Work | Test |
|---|---|---|
| 0 | Build seam. `platforms/gpu/` skeleton: `main.roc` (4.1) with the `Archive` target, `Host.roc` with stub hosted functions, generated 64-bit glue; `platforms/gpu/host/main.zig` defines the runtime hooks, calls `roc_init` and `roc_view`, and prints the ops; `build.zig` steps `gpu-apps` | `zig build gpu-smoke`: the counter's op list (codes, tags, names) equals the list from `Template` expects (`(1, ..., "window", ...)`); the hole call of `text_of` gives "0" |
| 1 | Core C1 (`Template` into core), C2 (`Effect.Call`), C3, C4 | `roc test` of core and the platform; `zig build test`; `zig build e2e-shp`; sizes of 22 apps within 0.5 KB (probe: equal for TodoMVC and counter, +110 B for fetch) |
| 2 | `packages/ui` (from the probe), `examples/gpu/` counter, todos, form, and `tests/unit/` expects with `TestHost` | `roc test`: the 7 probe expects and more (hole counts per event, as `TodoMvc.roc`) |
| 3 | Headless native host: fork or extract the engine (3.1), `TreeSink` with node prototypes (3.2), the canonical dump, the law check, a script driver (`click #inc`, `input #new milk`, `submit #new`), step limit and timeout | `zig build gpu-test`: each example runs its script; the law holds after each step; hole counts equal the `TestHost` counts of phase 2 |
| 4 | Layout engine (or the library's), prop table and parsers, dirty flags, layout boundaries; rect dump in the headless host | Golden rect dumps for fixed window sizes; a hole write in a fixed-size row relayouts only that row (counted) |
| 5 | Library integration: one window, render the tree, pointer and keyboard input, hit test, hover and pressed, click | Manual run; headless rendering to an image with a software Vulkan or GL (lavapipe, llvmpipe) as a smoke test (image size and a non-background pixel, not a pixel diff); hit-test unit tests on the rect tree |
| 6 | Widgets: text input (caret, selection, clipboard, IME commit), checkbox, slider, select popup, scroll with wheel and drag, focus and Tab | Headless key scripts: typing, Backspace, Enter, Tab; the model and the law after each |
| 7 | Effects on native, per the concurrency design: HTTP, timers, log and stdout, stdin lines; the main-thread reply queue | The form example against a local HTTP server started by the test; a reply to a removed item is dropped (`stat_dropped`) |
| 8 | Many windows, themes and tokens, images, fonts, HiDPI, `on_close` | Headless: open and close a second window by the model; theme switch restyles only token nodes (counted) |
| 9 | Release: path B (prebuilt host, `roc build` alone), bundle as the block platform is bundled (`scripts/release.sh`); then the web options of 4.5 | `roc build` of an example with the bundle URL makes a running executable on a clean machine (container) |

## 6. Risks

| Risk | Note |
|---|---|
| Native glue and erased callables on 64-bit | The block host's ABI was only used on wasm32. Phase 0 generates the glue for the GPU platform and calls a boxed hole before anything else |
| `output: Archive` is new in the compiler | Phase 0 links it (verified for the counter); the roc repo has `test/archive/` for it. Keep path A until B is probed |
| System libraries at run time | Static musl cannot load GPU drivers. Path A links with glibc through Zig; path B needs `.so` stubs in the platform and a glibc link probe |
| The engine extraction can break the web host | Fork first (phase 3), extract only behind the full web suite and the size table |
| Strings for props: a typo is silent | The check host reports unknown tags, prop names and unparsable values as broken-promise lines; the `Ui` constructors are the normal path, so apps rarely write names |
| Tag names collide with HTML printer rules | `table` (tbody) and the void names are not `Ui` tags; C3's `View.node` removes the tbody rule for any frontend that uses it |
| Immediate-mode libraries and handler timing | Handlers run after the walk; one extra frame per handler. Acceptable for apps; measure with the todo list of 1,000 items |
| Text input, IME and accessibility | The hardest widget; depends on the library. Accessibility (screen readers) is out of scope for version 1 |
| Roc single-thread rule | The concurrency design must post results to the main thread as bytes; running Roc on a second thread over shared values needs atomic refcounts, which this design does not assume |
| The model capture check is wasm-heap specific | Ported last (phase 8 or later); the other checks come in phase 3 |
| Library choice | Gooey, Knots or DVUI each fixes part of 3.7 (who lays out, who owns widget state, Linux backend). The tree, the engine and `Ui` do not depend on it; the adapter is one file |
