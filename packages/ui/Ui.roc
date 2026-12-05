import html.Html exposing [attr, class, el, text, text_of]
import core.View
import core.Lens
import core.Ctx
import core.Attr
import html.Anim
import core.TestHost
import "ui.css" as ui_css : Str

## Components for `packages/html` views (docs/gpu/blitz-design.md 8.3, milestone M5): Roc
## views over the model and plain CSS (`Ui.css`), the same on the web and the Blitz host
## (Blitz). Each keeps its state in the model behind a lens, so the static render (and so
## the render law) shows what is on screen. Keyboard: the WAI-ARIA authoring patterns
## (combobox, menu button, dialog, tree, slider, column header). Popups are layers in the
## page (a transparent backdrop closes them on an outside click); focus moves with
## `Ctx.focus!`. Ids: each component takes an id and names its parts `ID-...`.
##
## Motion (docs/ANIMATION_DESIGN.md 3, 5.1): the select's and the menu's popups, the dialog
## and the toasts enter and leave with `Html.transition(Anim.css({}))`. The host sets Headless
## UI v2's phase attributes (`data-closed`, `data-enter`, `data-leave`, `data-transition`) and
## `Ui.css` does the motion; a closed popup stays until its fade ended. Times and easings are
## the `--ui-in`, `--ui-out`, `--ui-ease-in` and `--ui-ease-out` properties. Under reduced
## motion (`prefers-reduced-motion: reduce`) there is no transition.
##
## Restyle with the `--ui-*` custom properties (`Ui.css`, `:root`), or with your own rules
## on the `ui-*` classes. Tailwind: `@theme` or plain CSS after `Ui.css`.
Ui :: [].{

	## The stylesheet of the components: put it in a `style` element (or in a
	## page's CSS) once. Colours, radius, spacing and fonts are `--ui-*` properties.
	css : Str
	css = ui_css

	# ---------------------------------------------------------------- select

	## An option of a `select`: the value the model keeps and the label shown.
	## The value names the option's element id, so keep it to letters, digits, `-`, `_`.
	Option : { value : Str, label : Str }

	## The state of a `select`: the chosen value, whether the list is open, and
	## the highlighted option while it is open.
	Select : { value : Str, open : Bool, active : Str }

	select_state : Str -> Ui.Select
	select_state = |value| { value, open: Bool.False, active: value }

	## A select (Blitz has no `<select>`): the WAI-ARIA select-only combobox. A
	## focusable `role=combobox` shows the chosen label; click, Enter, Space or the
	## arrows open a `role=listbox` popup. In it: Up, Down, Home, End, PageUp, PageDown
	## move the highlight, a letter jumps to the next label starting with it, Enter or
	## Space choose, Escape or Tab close; a click chooses; a click outside closes.
	## The focus stays on the combobox (`aria-activedescendant`).
	##
	## `labels` names, as a pair for `Html.scope`, what the option list reads and the
	## state the options read: the caller's paths of `options` and of `lens`, e.g.
	## `"fruits|fruit"` (a constant `options` reads nothing: name the state on both
	## sides, `"fruit|fruit"`). The list sits in `Html.scope(labels, ...)`, so a write
	## elsewhere skips it and the engine needs no compare of the state.
	select : Str, Str, Lens(s, Ui.Select), (s -> List(Ui.Option)) -> View(s)
	select = |labels, id, lens, options| {
		st = |m| lens.read(m)
		label = |m| {
			v = st(m).value
			match options(m).find_first(|o| o.value == v) {
				Ok(o) => o.label
				Err(_) => ""
			}
		}
		close = |m| lens.modify(m, |s| { ..s, open: Bool.False })
		el(
			"div",
			[attr("id", id), class("ui-select")],
			[
				el(
					"div",
					[
						attr("id", "${id}-button"),
						class("ui-select-button"),
						attr("role", "combobox"),
						attr("tabindex", "0"),
						attr("aria-haspopup", "listbox"),
						attr("aria-controls", "${id}-list"),
						# A select-only combobox has no text of its own to be named by
						# (accname): it is named by the chosen label (milestone M6, AT-SPI).
						Html.attr_of("aria-label", label),
						Html.attr_of("aria-expanded", |m| bool_str(st(m).open)),
						Html.attr_of("aria-activedescendant", |m| if (st(m).open) "${id}-opt-${st(m).active}" else ""),
						Html.on_click(|m| lens.modify(m, |s| { ..s, open: !s.open, active: s.value })),
						Html.on_key(|e, m| select_key(lens, options, e.key, m)),
					],
					[
						el("span", [class("ui-select-value")], [text_of(label)]),
						el("span", [class("ui-caret"), attr("aria-hidden", "true")], []),
					],
				),
				Html.show(|m| st(m).open, el("div", [class("ui-backdrop"), Html.on_click(close)], [])),
				Html.show(
					|m| st(m).open,
					el(
						"ul",
						[
							attr("id", "${id}-list"),
							class("ui-listbox"),
							Html.transition(Anim.css({})),
							attr("role", "listbox"),
							attr("tabindex", "-1"),
							# After an option's click (it chose): close, focus back on the combobox.
							Html.on_click_with(
								|m, ctx| {
									ctx.focus!("#${id}-button")
									close(m)
								},
							),
						],
						[Html.scope(labels, Html.each_with(Lens.new(options, |m, _| m), |o| o.value, lens, option_view(id)))],
					),
				),
			],
		)
	}

	# ---------------------------------------------------------------- menu

	## The state of a `menu`: open, and the highlighted item.
	Menu : { open : Bool, active : U64 }

	menu_state : Ui.Menu
	menu_state = { open: Bool.False, active: 0 }

	## An item of a `menu`: its label and what choosing it does to the model.
	MenuItem(s) : { label : Str, act : s -> s }

	## A menu button with a dropdown menu (the WAI-ARIA menu button): click, Enter,
	## Space or Down open the `role=menu` list with its first item highlighted (Up:
	## the last) and move the focus to it. In it: Up and Down (wrapping), Home and
	## End move, Enter or Space choose, Escape closes (the focus goes back to the
	## button), Tab closes. A click chooses; a click outside closes.
	menu : Str, Str, Lens(s, Ui.Menu), List(Ui.MenuItem(s)) -> View(s)
	menu = |id, label, lens, items| {
		n = items.len()
		st = |m| lens.read(m)
		open_at! = |m, i, ctx| {
			ctx.focus!("#${id}-list")
			lens.modify(m, |_| { open: Bool.True, active: i })
		}
		close! = |m, ctx| {
			ctx.focus!("#${id}-button")
			lens.modify(m, |s| { ..s, open: Bool.False })
		}
		run! = |m, i, ctx|
			match items.get(i) {
				Ok(it) => (it.act)(close!(m, ctx))
				Err(_) => close!(m, ctx)
			}
		item_view = |it, i|
			el(
				"li",
				[
					attr("id", "${id}-item-${i.to_str()}"),
					attr("role", "menuitem"),
					Html.class_of(|m| if (st(m).active == i) "ui-menuitem ui-active" else "ui-menuitem"),
					Html.on_click_with(|m, ctx| run!(m, i, ctx)),
					Html.on("mouseenter", |_, m| lens.modify(m, |s| { ..s, active: i })),
				],
				[text(it.label)],
			)
		key! = |k, m, ctx| {
			a = st(m).active
			last = n.minus_saturated(1)
			set = |i| lens.modify(m, |s| { ..s, active: i })
			match k {
				"ArrowDown" => set(if (a >= last) 0 else a + 1)
				"ArrowUp" => set(if (a == 0) last else a - 1)
				"Home" => set(0)
				"End" => set(last)
				"Enter" | " " => run!(m, a, ctx)
				"Escape" | "Tab" => close!(m, ctx)
				_ => m
			}
		}
		el(
			"div",
			[attr("id", id), class("ui-menu")],
			[
				el(
					"button",
					[
						attr("id", "${id}-button"),
						attr("type", "button"),
						class("ui-menu-button"),
						attr("aria-haspopup", "menu"),
						attr("aria-controls", "${id}-list"),
						Html.attr_of("aria-expanded", |m| bool_str(st(m).open)),
						Html.on_click_with(|m, ctx| if (st(m).open) close!(m, ctx) else open_at!(m, 0, ctx)),
						Html.on_key_with(
							|e, m, ctx|
								match e.key {
									"ArrowDown" => open_at!(m, 0, ctx)
									"ArrowUp" => open_at!(m, n.minus_saturated(1), ctx)
									_ => m
								},
						),
					],
					[text(label), el("span", [class("ui-caret"), attr("aria-hidden", "true")], [])],
				),
				Html.show(|m| st(m).open, el("div", [class("ui-backdrop"), Html.on_click(|m| lens.modify(m, |s| { ..s, open: Bool.False }))], [])),
				Html.show(
					|m| st(m).open,
					el(
						"ul",
						[
							attr("id", "${id}-list"),
							class("ui-menu-list"),
							Html.transition(Anim.css({})),
							attr("role", "menu"),
							attr("tabindex", "-1"),
							attr("aria-labelledby", "${id}-button"),
							Html.attr_of("aria-activedescendant", |m| "${id}-item-${st(m).active.to_str()}"),
							Html.on_key_with(|e, m, ctx| key!(e.key, m, ctx)),
						],
						items.map_with_index(|it, i| item_view(it, i)),
					),
				),
			],
		)
	}

	# ---------------------------------------------------------------- dialog

	## The state of a `dialog`: open, and the selector of the element that gets
	## the focus back when it closes.
	Dialog : { open : Bool, back : Str }

	dialog_state : Ui.Dialog
	dialog_state = { open: Bool.False, back: "" }

	## A click handler that opens dialog `id` and focuses its first field;
	## `back` (a selector, usually the opener's `#id`) gets the focus back on close.
	open_dialog : Lens(s, Ui.Dialog), Str, Str -> Attr(s)
	open_dialog = |lens, id, back|
		Html.on_click_with(
			|m, ctx| {
				ctx.focus!(focusables(id))
				lens.modify(m, |_| { open: Bool.True, back })
			},
		)

	## A click handler that closes the dialog (a Cancel or OK button inside it;
	## put your own handler first to act on the model).
	close_dialog : Lens(s, Ui.Dialog) -> Attr(s)
	close_dialog = |lens| Html.on_click_with(|m, ctx| dialog_close!(lens, m, ctx))

	## A modal dialog in the window (the WAI-ARIA modal dialog): a dimmed backdrop
	## over the page (a click on it closes), a `role=dialog` box with `aria-modal`
	## and a title. Tab and Shift+Tab stay inside (two focus guards wrap to the
	## first and the last field); Escape closes; the focus goes back to `back`.
	dialog : Str, Lens(s, Ui.Dialog), Str, List(View(s)) -> View(s)
	dialog = |id, lens, title, body| {
		# The DVUI host's meaning of `focus`, which the Blitz host keeps: "false" on blur.
		guard = |to_last|
			el(
				"span",
				[
					class("ui-focus-guard"),
					attr("tabindex", "0"),
					Html.on_with(
						"focus",
						|v, m, ctx| {
							if v != "false" {
								if to_last ctx.focus_last!(focusables(id)) else ctx.focus!(focusables(id))
							}
							m
						},
					),
				],
				[],
			)
		Html.show(
			|m| lens.read(m).open,
			el(
				"div",
				[class("ui-layer")],
				[
					el("div", [class("ui-backdrop ui-dim"), Html.transition(Anim.css({})), Html.on_click_with(|m, ctx| dialog_close!(lens, m, ctx))], []),
					el(
						"div",
						[
							attr("id", id),
							class("ui-dialog"),
							Html.transition(Anim.css({})),
							attr("role", "dialog"),
							attr("aria-modal", "true"),
							attr("aria-labelledby", "${id}-title"),
							attr("tabindex", "-1"),
							Html.on_key_with(|e, m, ctx| if (e.key == "Escape") dialog_close!(lens, m, ctx) else m),
						],
						[
							guard(Bool.True),
							el("h2", [attr("id", "${id}-title"), class("ui-dialog-title")], [text(title)]),
							el("div", [class("ui-dialog-body")], body),
							guard(Bool.False),
						],
					),
				],
			),
		)
	}

	# ---------------------------------------------------------------- toasts

	## A toast: its number (it names the element, `ID-N`) and its message.
	Toast : { id : U64, text : Str }

	## The toasts on screen, the oldest first, and the number of the next one.
	Toasts : { items : List(Ui.Toast), next : U64 }

	toasts_state : Ui.Toasts
	toasts_state = { items: [], next: 0 }

	## Show a new toast with this message, after the others.
	toast : Ui.Toasts, Str -> Ui.Toasts
	toast = |t, msg| { items: t.items.append({ id: t.next, text: msg }), next: t.next + 1 }

	## Close the oldest toast. For toasts that close after a time, call it from a timer:
	## `Html.show(|m| !m.toasts.items.is_empty(), Html.every(4000, |_, m| { ..m, toasts: Ui.toast_drop(m.toasts) }))`.
	toast_drop : Ui.Toasts -> Ui.Toasts
	toast_drop = |t| { ..t, items: t.items.drop_first(1) }

	## The toasts (Headless UI's notification): a `role=status` live region in the bottom
	## right corner of the window, so a screen reader reads a new message. Each toast has a
	## close button. A toast fades and moves up when it comes, and fades when it goes.
	toasts : Str, Lens(s, Ui.Toasts) -> View(s)
	toasts = |id, lens| {
		items = Lens.new(|m| lens.read(m).items, |m, f| lens.modify(m, |t| { ..t, items: f(t.items) }))
		el(
			"div",
			[attr("id", id), class("ui-toasts"), attr("role", "status"), attr("aria-live", "polite")],
			[Html.each(items, |t| t.id.to_str(), toast_view(id))],
		)
	}

	# ---------------------------------------------------------------- slider

	## The state of a `slider`: its value, and a drag in progress (the track's left
	## edge and width in client px, from the pointerdown).
	Slider : { value : I64, drag : Bool, x0 : I64, w : I64 }

	slider_state : I64 -> Ui.Slider
	slider_state = |value| { value, drag: Bool.False, x0: 0, w: 1 }

	## The range of a `slider`.
	SliderRange : { min : I64, max : I64, step : I64 }

	## A slider (`<input type=range>` is neither painted nor interactive in Blitz):
	## a focusable `role=slider` with `aria-valuenow`. Left/Down and Right/Up move by
	## a step, PageDown/PageUp by ten, Home and End to the ends; a pointer down on
	## the track sets the value and a drag follows the pointer. The fill and the
	## thumb are drawn by CSS from `--ui-p` (no child elements, so the pointer's
	## place is on the slider itself).
	slider : Str, Str, Lens(s, Ui.Slider), Ui.SliderRange -> View(s)
	slider = |id, label, lens, r| {
		st = |m| lens.read(m)
		at = |x, w| range_at(r, x, w)
		el(
			"div",
			[],
			[
				el(
					"div",
					[
						attr("id", id),
						class("ui-slider"),
						attr("role", "slider"),
						attr("tabindex", "0"),
						attr("aria-label", label),
						attr("aria-valuemin", r.min.to_str()),
						attr("aria-valuemax", r.max.to_str()),
						Html.attr_of("aria-valuenow", |m| st(m).value.to_str()),
						Html.style_of("--ui-p", |m| "${percent(st(m).value - r.min, r.max - r.min)}%"),
						Html.on(
							"pointerdown",
							|ev, m| {
								p = pointer(ev)
								lens.modify(m, |s| { ..s, value: at(p.ox, p.w), drag: Bool.True, x0: p.cx - p.ox, w: p.w })
							},
						),
						Html.on_key(|e, m| lens.modify(m, |s| { ..s, value: range_key(r, e.key, s.value) })),
					],
					[],
				),
				Html.show(
					|m| st(m).drag,
					drag_layer(
						"ew-resize",
						|ev, m| {
							p = pointer(ev)
							lens.modify(m, |s| { ..s, value: at(p.cx - s.x0, s.w) })
						},
						|m| lens.modify(m, |s| { ..s, drag: Bool.False }),
					),
				),
			],
		)
	}

	# ---------------------------------------------------------------- colour picker

	## The state of a `color_picker`: hue (0 to 359), saturation and value (0 to
	## 100), the text of its hex field, and a drag (1 the area, 2 the hue bar) with
	## the dragged box's client rect.
	Color : { h : I64, s : I64, v : I64, text : Str, drag : U8, x0 : I64, y0 : I64, w : I64, ht : I64 }

	## A colour from "#rrggbb" (black when it does not parse).
	color_state : Str -> Ui.Color
	color_state = |hex| {
		(h, s, v) = match hex_rgb(hex) {
			Ok(rgb) => rgb_hsv(rgb)
			Err(_) => (0, 0, 0)
		}
		with_text({ h, s, v, text: "", drag: 0, x0: 0, y0: 0, w: 1, ht: 1 })
	}

	## The colour as "#rrggbb".
	color_hex : Ui.Color -> Str
	color_hex = |c| rgb_hex(hsv_rgb(c.h, c.s, c.v))

	## A colour picker: a saturation and brightness area over the hue, a hue bar,
	## a swatch and a hex field. The area and the hue bar are `role=slider`s:
	## arrows move by 1 (the area: Left/Right saturation, Up/Down brightness),
	## PageUp/PageDown by 10; a pointer down sets the colour and a drag follows. The
	## hex field takes "#rrggbb" as it is typed.
	color_picker : Str, Lens(s, Ui.Color) -> View(s)
	color_picker = |id, lens| {
		st = |m| lens.read(m)
		set_sv = |c, x, y| with_text({ ..c, s: frac(x, c.w, 100), v: 100 - frac(y, c.ht, 100) })
		set_h = |c, x| with_text({ ..c, h: frac(x, c.w, 359) })
		el(
			"div",
			[attr("id", id), class("ui-color")],
			[
				el(
					"div",
					[
						attr("id", "${id}-area"),
						class("ui-color-area"),
						attr("role", "slider"),
						attr("tabindex", "0"),
						attr("aria-label", "Saturation and brightness"),
						Html.attr_of("aria-valuetext", |m| "saturation ${st(m).s.to_str()}%, brightness ${st(m).v.to_str()}%"),
						Html.style_of("background-color", |m| "hsl(${st(m).h.to_str()}, 100%, 50%)"),
						Html.style_of("--ui-x", |m| "${st(m).s.to_str()}%"),
						Html.style_of("--ui-y", |m| "${(100 - st(m).v).to_str()}%"),
						Html.on(
							"pointerdown",
							|ev, m| {
								p = pointer(ev)
								lens.modify(m, |c| set_sv({ ..c, drag: 1, x0: p.cx - p.ox, y0: p.cy - p.oy, w: p.w, ht: p.h }, p.ox, p.oy))
							},
						),
						Html.on_key(|e, m| lens.modify(m, |c| area_key(c, e.key))),
					],
					[],
				),
				el(
					"div",
					[
						attr("id", "${id}-hue"),
						class("ui-color-hue"),
						attr("role", "slider"),
						attr("tabindex", "0"),
						attr("aria-label", "Hue"),
						attr("aria-valuemin", "0"),
						attr("aria-valuemax", "359"),
						Html.attr_of("aria-valuenow", |m| st(m).h.to_str()),
						Html.style_of("--ui-p", |m| "${percent(st(m).h, 359)}%"),
						Html.on(
							"pointerdown",
							|ev, m| {
								p = pointer(ev)
								lens.modify(m, |c| set_h({ ..c, drag: 2, x0: p.cx - p.ox, y0: p.cy - p.oy, w: p.w, ht: p.h }, p.ox))
							},
						),
						Html.on_key(|e, m| lens.modify(m, |c| with_text({ ..c, h: clamp(step_key(e.key, c.h, 1, 10, 0, 359), 0, 359) }))),
					],
					[],
				),
				el(
					"div",
					[class("ui-color-row")],
					[
						el("div", [attr("id", "${id}-swatch"), class("ui-color-swatch"), Html.style_of("background-color", |m| color_hex(st(m)))], []),
						el(
							"input",
							[
								attr("id", "${id}-hex"),
								class("ui-color-hex"),
								attr("aria-label", "Hex colour"),
								attr("spellcheck", "false"),
								Html.prop_of("value", |m| st(m).text),
								Html.on_input(
									|v, m|
										lens.modify(
											m,
											|c|
												match hex_rgb(v) {
													Ok(rgb) => {
														(h, s, val) = rgb_hsv(rgb)
														{ ..c, h, s, v: val, text: v }
													}
													Err(_) => { ..c, text: v }
												},
										),
								),
							],
							[],
						),
					],
				),
				Html.show(
					|m| st(m).drag != 0,
					drag_layer(
						"crosshair",
						|ev, m| {
							p = pointer(ev)
							lens.modify(m, |c| if (c.drag == 1) set_sv(c, p.cx - c.x0, p.cy - c.y0) else set_h(c, p.cx - c.x0))
						},
						|m| lens.modify(m, |c| { ..c, drag: 0 }),
					),
				),
			],
		)
	}

	# ---------------------------------------------------------------- tree view

	## A node of a `tree`, in pre-order: its depth (0 for a root) says where it
	## hangs; a node is a branch when the next node is deeper. The id names the
	## node's element, so keep it to letters, digits, `-`, `_`.
	TreeItem : { id : Str, label : Str, depth : U64 }

	## The state of a `tree`: the expanded nodes, the highlighted one (the
	## keyboard's) and the selected one.
	Tree : { open : List(Str), active : Str, selected : Str }

	tree_state : Ui.Tree
	tree_state = { open: [], active: "", selected: "" }

	## A tree view (the WAI-ARIA tree): a focusable `role=tree` of `role=treeitem`
	## rows (`aria-level`, `aria-expanded`, `aria-selected`; the focus stays on the
	## tree, `aria-activedescendant`). Up and Down move over the shown nodes, Right
	## expands a branch or moves into it, Left collapses or moves to the parent, Home
	## and End, Enter or Space select. A click selects; a click on the arrow expands.
	##
	## `labels` names, as a pair for `Html.scope`, what the shown rows read and the
	## state the rows read: the rows follow the expanded nodes, so the left side has the
	## caller's paths of `items` and of `lens`, the right side that of `lens`, e.g.
	## `"files tree|tree"` (`"tree|tree"` for constant `items`). The rows sit in
	## `Html.scope(labels, ...)`, so a write elsewhere skips them and the engine needs no
	## compare of the state.
	tree : Str, Str, Str, Lens(s, Ui.Tree), (s -> List(Ui.TreeItem)) -> View(s)
	tree = |labels, id, label, lens, items| {
		rows = Lens.new(|m| tree_rows(items(m), lens.read(m).open), |m, _| m)
		el(
			"ul",
			[
				attr("id", id),
				class("ui-tree"),
				attr("role", "tree"),
				attr("tabindex", "0"),
				attr("aria-label", label),
				Html.attr_of("aria-activedescendant", |m| if (lens.read(m).active == "") "" else "${id}-node-${lens.read(m).active}"),
				Html.on_key(|e, m| tree_key(lens, items, e.key, m)),
			],
			[Html.scope(labels, Html.each_with(rows, |r| r.id, lens, tree_row(id)))],
		)
	}

	# ---------------------------------------------------------------- table

	## A column of a `table`: its title, its width in px (the start; the user can
	## resize it), the cell view of a row, and the order the column sorts by.
	Column(a) : { title : Str, width : U64, cell : View(a), order : a, a -> [Before, Same, After] }

	## The state of a `table`: the sorted column (1 + its index; 0 for none) and
	## direction, the column widths the user set, a column resize in progress (1 +
	## the column; the pointer's x and the width at its start), and the window of
	## the body's rows (culled: `Html.each_window`).
	Table : { sort : U64, desc : Bool, widths : List(U64), drag : U64, x0 : I64, w0 : U64, win : Html.ListWindow }

	## A table state for rows of `row` px in a body `height` px high.
	table_state : U64, U64 -> Ui.Table
	table_state = |row, height| { sort: 0, desc: Bool.False, widths: [], drag: 0, x0: 0, w0: 0, win: Html.list_window(row, height) }

	## A data table (`role=table` of `role=row`s and `role=cell`s on a CSS grid):
	## sortable headers (a header's button sorts the rows behind `rows` by its
	## column, again for descending; `aria-sort`), resizable columns (drag the
	## `role=separator` handle at a header's right edge, or focus it and press Left
	## and Right), and a scrolling body that mounts only the rows it shows. Sorting
	## writes the list in its new order.
	##
	## `labels` is the caller's path of `lens` (the table state), e.g. `"table"`: the
	## write labels of the body's scroll handler, which writes only the window of the
	## state, so a scroll skips the parts in scopes of other fields (a `select`'s
	## options, a `tree`'s rows).
	table : Str, Str, Lens(s, Ui.Table), Lens(s, List(a)), (a -> Str), List(Ui.Column(a)) -> View(s)
	table = |labels, id, lens, rows, key, cols| {
		st = |m| lens.read(m)
		width = |m, i|
			match st(m).widths.get(i) {
				Ok(w) => w
				Err(_) =>
					match cols.get(i) {
						Ok(c) => c.width
						Err(_) => 100
					}
			}
		all_widths = |m| cols.map_with_index(|_, i| width(m, i))
		set_width = |m, i, w| lens.modify(m, |t| { ..t, widths: all_widths(m).map_with_index(|x, j| if (j == i) U64.max(w, 40) else x) })
		sort_by = |m, i| {
			t = st(m)
			desc = t.sort == i + 1 and !t.desc
			m2 = match cols.get(i) {
				Ok(c) => rows.modify(m, |xs| if desc xs.sort_with(c.order).rev() else xs.sort_with(c.order))
				Err(_) => m
			}
			lens.modify(m2, |s| { ..s, sort: i + 1, desc })
		}
		header = |c, i|
			el(
				"div",
				[
					class("ui-th"),
					attr("role", "columnheader"),
					Html.attr_of(
						"aria-sort",
						|m|
							if st(m).sort != i + 1 {
								"none"
							} else if st(m).desc {
								"descending"
							} else {
								"ascending"
							},
					),
				],
				[
					el(
						"button",
						[attr("type", "button"), attr("id", "${id}-sort-${i.to_str()}"), class("ui-th-button"), Html.on_click(|m| sort_by(m, i))],
						[
							text(c.title),
							el("span", [Html.class_of(|m| if st(m).sort != i + 1 "ui-sort" else if st(m).desc "ui-sort ui-desc" else "ui-sort ui-asc"), attr("aria-hidden", "true")], []),
						],
					),
					el(
						"span",
						[
							attr("id", "${id}-resize-${i.to_str()}"),
							class("ui-col-resize"),
							attr("role", "separator"),
							attr("aria-orientation", "vertical"),
							attr("tabindex", "0"),
							attr("aria-label", "Resize ${c.title}"),
							attr("aria-valuemin", "40"),
							Html.attr_of("aria-valuenow", |m| width(m, i).to_str()),
							Html.on(
								"pointerdown",
								|ev, m| {
									p = pointer(ev)
									lens.modify(m, |t| { ..t, drag: i + 1, x0: p.cx, w0: width(m, i) })
								},
							),
							Html.on_key(
								|e, m|
									match e.key {
										"ArrowRight" => set_width(m, i, width(m, i) + 8)
										"ArrowLeft" => set_width(m, i, width(m, i).minus_saturated(8))
										_ => m
									},
							),
						],
						[],
					),
				],
			)
		row_view = el(
			"div",
			[class("ui-tr"), attr("role", "row")],
			cols.map(|c| el("div", [class("ui-td"), attr("role", "cell")], [c.cell])),
		)
		win = Lens.new(|m| st(m).win, |m, f| lens.modify(m, |t| { ..t, win: f(t.win) }))
		el(
			"div",
			[
				attr("id", id),
				class("ui-table"),
				attr("role", "table"),
				Html.attr_of("aria-rowcount", |m| (rows.read(m).len() + 1).to_str()),
				Html.style_of("--ui-cols", |m| Str.join_with(all_widths(m).map(|w| "${w.to_str()}px"), " ")),
			],
			[
				el("div", [class("ui-tr ui-thead"), attr("role", "row")], cols.map_with_index(|c, i| header(c, i))),
				el("div", [attr("id", "${id}-body"), class("ui-table-body"), Html.on_window_scroll(win).writes(labels)], Html.window_rows(rows, key, win, "div", row_view)),
				Html.show(
					|m| st(m).drag != 0,
					drag_layer(
						"col-resize",
						|ev, m| {
							t = st(m)
							p = pointer(ev)
							w = t.w0.to_i64_wrap() + p.cx - t.x0
							set_width(m, t.drag - 1, if (w < 40) 40.U64 else w.to_u64_wrap())
						},
						|m| lens.modify(m, |t| { ..t, drag: 0 }),
					),
				),
			],
		)
	}
}

# ---------------------------------------------------------------- shared

bool_str : Bool -> Str
bool_str = |b| if b "true" else "false"

# The ids of the focusable elements of dialog `id`, in document order, as one selector.
# `:disabled`, not `[disabled]`: a control in a disabled fieldset is disabled too.
focusables : Str -> Str
focusables = |id|
	["button:not(:disabled)", "input:not(:disabled)", "textarea:not(:disabled)", "[tabindex=\"0\"]:not(.ui-focus-guard)", "a[href]"]
	.map(|q| "#${id} ${q}")
	|> Str.join_with(", ")

dialog_close! : Lens(s, Ui.Dialog), s, Ctx(s) => s
dialog_close! = |lens, m, ctx| {
	back = lens.read(m).back
	if back != "" {
		ctx.focus!(back)
	}
	lens.modify(m, |d| { ..d, open: Bool.False })
}

# A toast of `Ui.toasts`: its message and a close button (the item removes itself).
toast_view : Str -> View(Ui.Toast)
toast_view = |id|
	el(
		"div",
		[Html.attr_of("id", |t| "${id}-${t.id.to_str()}"), class("ui-toast"), Html.transition(Anim.css({}))],
		[
			el("span", [class("ui-toast-text")], [text_of(|t| t.text)]),
			el("button", [attr("type", "button"), class("ui-toast-close"), attr("aria-label", "Close"), Html.on_click_remove({})], []),
		],
	)

# A full-window layer during a drag: it gets the pointer's moves and its release, wherever
# the pointer is (no pointer capture on the Blitz host).
drag_layer : Str, (Str, s -> s), (s -> s) -> View(s)
drag_layer = |cursor, move, up|
	el("div", [class("ui-drag-layer"), attr("style", "cursor: ${cursor}"), Html.on("pointermove", move), Html.on("pointerup", |_, m| up(m))], [])

# Pointer event data: "CX CY OX OY W H" (client point, point in the target's box, its size).
Pointer : { cx : I64, cy : I64, ox : I64, oy : I64, w : I64, h : I64 }

pointer : Str -> Pointer
pointer = |ev| {
	n = ev.split_on(" ").map(|t| I64.from_str(t) ?? 0)
	at = |i| n.get(i) ?? 0
	{ cx: at(0), cy: at(1), ox: at(2), oy: at(3), w: at(4), h: at(5) }
}

clamp : I64, I64, I64 -> I64
clamp = |x, lo, hi| if x < lo lo else if x > hi hi else x

# `x` of `w` px as 0 to `top`, rounded and clamped.
frac : I64, I64, I64 -> I64
frac = |x, w, top| if w <= 0 0 else clamp((clamp(x, 0, w) * top + w // 2) // w, 0, top)

# `x` of `total` as a percentage with one decimal ("40.5").
percent : I64, I64 -> Str
percent = |x, total| {
	t = if (total <= 0) 1 else total
	tenths = (clamp(x, 0, t) * 1000 + t // 2) // t
	"${(tenths // 10).to_str()}.${(tenths % 10).to_str()}"
}

# The value at `x` px of a `w` px track, snapped to the step.
range_at : Ui.SliderRange, I64, I64 -> I64
range_at = |r, x, w| {
	span = r.max - r.min
	raw = if (w <= 0) 0 else (clamp(x, 0, w) * span + w // 2) // w
	snap(r, r.min + raw)
}

snap : Ui.SliderRange, I64 -> I64
snap = |r, v| {
	step = if (r.step <= 0) 1 else r.step
	clamp(r.min + (v - r.min + step // 2) // step * step, r.min, r.max)
}

range_key : Ui.SliderRange, Str, I64 -> I64
range_key = |r, k, v| {
	step = if (r.step <= 0) 1 else r.step
	snap(r, step_key(k, v, step, step * 10, r.min, r.max))
}

# A slider's keys: arrows by `small`, PageUp/PageDown by `big`, Home and End.
step_key : Str, I64, I64, I64, I64, I64 -> I64
step_key = |k, v, small, big, lo, hi|
	match k {
		"ArrowRight" | "ArrowUp" => v + small
		"ArrowLeft" | "ArrowDown" => v - small
		"PageUp" => v + big
		"PageDown" => v - big
		"Home" => lo
		"End" => hi
		_ => v
	}

area_key : Ui.Color, Str -> Ui.Color
area_key = |c, k|
	match k {
		"ArrowRight" => with_text({ ..c, s: clamp(c.s + 1, 0, 100) })
		"ArrowLeft" => with_text({ ..c, s: clamp(c.s - 1, 0, 100) })
		"ArrowUp" => with_text({ ..c, v: clamp(c.v + 1, 0, 100) })
		"ArrowDown" => with_text({ ..c, v: clamp(c.v - 1, 0, 100) })
		"PageUp" => with_text({ ..c, v: clamp(c.v + 10, 0, 100) })
		"PageDown" => with_text({ ..c, v: clamp(c.v - 10, 0, 100) })
		_ => c
	}

with_text : Ui.Color -> Ui.Color
with_text = |c| { ..c, text: Ui.color_hex(c) }

# ---- colour conversions (h 0 to 359, s and v 0 to 100) ----

hsv_rgb : I64, I64, I64 -> (I64, I64, I64)
hsv_rgb = |h, s, v| {
	vf = v.to_f64() / 100.0
	c = vf * s.to_f64() / 100.0
	hp = h.to_f64() / 60.0
	sector = (h % 360) // 60
	m2 = hp - (sector // 2 * 2).to_f64()
	xf = c * (1.0 - (if (m2 - 1.0 < 0.0) 1.0 - m2 else m2 - 1.0))
	(r1, g1, b1) = match sector {
		0 => (c, xf, 0.0)
		1 => (xf, c, 0.0)
		2 => (0.0, c, xf)
		3 => (0.0, xf, c)
		4 => (xf, 0.0, c)
		_ => (c, 0.0, xf)
	}
	mf = vf - c
	ch = |x| clamp(((x + mf) * 255.0).round_to_i64_try() ?? 0, 0, 255)
	(ch(r1), ch(g1), ch(b1))
}

rgb_hsv : (I64, I64, I64) -> (I64, I64, I64)
rgb_hsv = |(r, g, b)| {
	mx = I64.max(r, I64.max(g, b))
	mn = I64.min(r, I64.min(g, b))
	d = mx - mn
	hf =
		if d == 0 {
			0.0
		} else if mx == r {
			60.0 * (g - b).to_f64() / d.to_f64()
		} else if mx == g {
			60.0 * ((b - r).to_f64() / d.to_f64() + 2.0)
		} else {
			60.0 * ((r - g).to_f64() / d.to_f64() + 4.0)
		}
	h = (if (hf < 0.0) hf + 360.0 else hf).round_to_i64_try() ?? 0
	s = if (mx == 0) 0 else ((d * 100).to_f64() / mx.to_f64()).round_to_i64_try() ?? 0
	v = ((mx * 100).to_f64() / 255.0).round_to_i64_try() ?? 0
	(h % 360, s, v)
}

hex_rgb : Str -> Try((I64, I64, I64), [BadHex])
hex_rgb = |t| {
	s = t.trim().drop_prefix("#")
	bytes = s.to_utf8()
	if bytes.len() != 6 {
		Err(BadHex)
	} else {
		part = |i| U8.from_str("0x${Str.from_utf8(bytes.sublist({ start: i, len: 2 })) ?? ""}")
		match (part(0), part(2), part(4)) {
			(Ok(r), Ok(g), Ok(b)) => Ok((r.to_i64(), g.to_i64(), b.to_i64()))
			_ => Err(BadHex)
		}
	}
}

rgb_hex : (I64, I64, I64) -> Str
rgb_hex = |(r, g, b)| "#${hex2(r)}${hex2(g)}${hex2(b)}"

hex2 : I64 -> Str
hex2 = |n| {
	digits = "0123456789abcdef".to_utf8()
	d = |i| digits.get(i.to_u64_wrap()) ?? '0'
	Str.from_utf8([d(clamp(n, 0, 255) // 16), d(clamp(n, 0, 255) % 16)]) ?? "00"
}

# ---- select ----

option_view : Str -> View(Lens.Shared(Ui.Option, Ui.Select))
option_view = |id|
	el(
		"li",
		[
			Html.attr_of("id", |p| "${id}-opt-${p.local.value}"),
			attr("role", "option"),
			Html.class_of(|p| if (p.local.value == p.shared.active) "ui-option ui-active" else "ui-option"),
			Html.attr_of("aria-selected", |p| bool_str(p.local.value == p.shared.value)),
			Html.on_click(|p| { ..p, shared: { ..p.shared, value: p.local.value } }),
			Html.on("mouseenter", |_, p| { ..p, shared: { ..p.shared, active: p.local.value } }),
		],
		[text_of(|p| p.local.label)],
	)

select_key : Lens(s, Ui.Select), (s -> List(Ui.Option)), Str, s -> s
select_key = |lens, options, k, m| {
	st = lens.read(m)
	os = options(m)
	last = os.len().minus_saturated(1)
	at = |i|
		match os.get(i) {
			Ok(o) => o.value
			Err(_) => st.active
		}
	idx = os.find_first_index(|o| o.value == st.active) ?? 0
	set = |f| lens.modify(m, f)
	if st.open {
		match k {
			"ArrowDown" => set(|s| { ..s, active: at(U64.min(idx + 1, last)) })
			"ArrowUp" => set(|s| { ..s, active: at(idx.minus_saturated(1)) })
			"Home" | "PageUp" => set(|s| { ..s, active: at(0) })
			"End" | "PageDown" => set(|s| { ..s, active: at(last) })
			"Enter" | " " => set(|s| { ..s, value: s.active, open: Bool.False })
			"Escape" | "Tab" => set(|s| { ..s, open: Bool.False })
			_ => set(|s| { ..s, active: typeahead(os, idx, k, s.active) })
		}
	} else {
		match k {
			"ArrowDown" | "ArrowUp" | "Enter" | " " => set(|s| { ..s, open: Bool.True, active: s.value })
			"Home" => set(|s| { ..s, open: Bool.True, active: at(0) })
			"End" => set(|s| { ..s, open: Bool.True, active: at(last) })
			_ => m
		}
	}
}

# A letter: the next option after `idx` whose label starts with it (ASCII, any case).
typeahead : List(Ui.Option), U64, Str, Str -> Str
typeahead = |os, idx, k, cur| {
	n = os.len()
	if k.count_utf8_bytes() != 1 or n == 0 {
		cur
	} else {
		c = k.with_ascii_lowercased()
		order : List(U64)
		order = (1.U64..=n).iter().map(|d| (idx + d) % n).collect()
		hit = order.find_first(
			|i|
				match os.get(i) {
					Ok(o) => o.label.with_ascii_lowercased().starts_with(c)
					Err(_) => Bool.False
				},
		)
		match hit {
			Ok(i) =>
				match os.get(i) {
					Ok(o) => o.value
					Err(_) => cur
				}
			Err(_) => cur
		}
	}
}

# ---- tree ----

TreeRow : { id : Str, label : Str, depth : U64, kids : Bool, expanded : Bool, parent : Str }

# The shown rows: the nodes whose ancestors are all expanded.
tree_rows : List(Ui.TreeItem), List(Str) -> List(TreeRow)
tree_rows = |items, open| {
	start = { out: [], path: [] }
	items.fold_with_index(
		start,
		|acc, it, i| {
			path = acc.path.keep_if(|p| p.depth < it.depth)
			parent = match path.last() {
				Ok(p) => p.id
				Err(_) => ""
			}
			shown = path.all(|p| p.expanded)
			kids = match items.get(i + 1) {
				Ok(nx) => nx.depth > it.depth
				Err(_) => Bool.False
			}
			expanded = kids and open.contains(it.id)
			row = { id: it.id, label: it.label, depth: it.depth, kids, expanded, parent }
			{ out: if shown acc.out.append(row) else acc.out, path: path.append({ depth: it.depth, id: it.id, expanded }) }
		},
	).out
}

tree_key : Lens(s, Ui.Tree), (s -> List(Ui.TreeItem)), Str, s -> s
tree_key = |lens, items, k, m| {
	st = lens.read(m)
	rows = tree_rows(items(m), st.open)
	last = rows.len().minus_saturated(1)
	found = rows.find_first_index(|r| r.id == st.active)
	idx = found ?? 0
	go = |i|
		match rows.get(i) {
			Ok(r) => lens.modify(m, |t| { ..t, active: r.id })
			Err(_) => m
		}
	open_set = |id, on| lens.modify(m, |t| { ..t, open: if on t.open.append(id) else t.open.keep_if(|o| o != id) })
	match (k, found) {
		("ArrowDown", Err(_)) | ("ArrowUp", Err(_)) | ("Home", _) => go(0)
		("ArrowDown", Ok(_)) => go(U64.min(idx + 1, last))
		("ArrowUp", Ok(_)) => go(idx.minus_saturated(1))
		("End", _) => go(last)
		("ArrowRight", Ok(_)) =>
			match rows.get(idx) {
				Ok(r) if r.kids and !r.expanded => open_set(r.id, Bool.True)
				Ok(r) if r.expanded => go(idx + 1)
				_ => m
			}
		("ArrowLeft", Ok(_)) =>
			match rows.get(idx) {
				Ok(r) if r.expanded => open_set(r.id, Bool.False)
				Ok(r) if r.parent != "" => lens.modify(m, |t| { ..t, active: r.parent })
				_ => m
			}
		("Enter", Ok(_)) | (" ", Ok(_)) => lens.modify(m, |t| { ..t, selected: t.active })
		_ => m
	}
}

tree_row : Str -> View(Lens.Shared(TreeRow, Ui.Tree))
tree_row = |id|
	el(
		"li",
		[
			Html.attr_of("id", |p| "${id}-node-${p.local.id}"),
			attr("role", "treeitem"),
			Html.attr_of("aria-level", |p| (p.local.depth + 1).to_str()),
			Html.attr_of("aria-expanded", |p| if p.local.kids bool_str(p.local.expanded) else ""),
			Html.attr_of("aria-selected", |p| bool_str(p.local.id == p.shared.selected)),
			Html.class_of(
				|p| {
					a = if (p.local.id == p.shared.active) " ui-active" else ""
					s = if (p.local.id == p.shared.selected) " ui-selected" else ""
					"ui-treeitem${a}${s}"
				},
			),
			Html.style_of("padding-left", |p| "${(p.local.depth * 16 + 4).to_str()}px"),
			Html.on_click(|p| { ..p, shared: { ..p.shared, active: p.local.id, selected: p.local.id } }),
		],
		[
			el(
				"span",
				[
					Html.class_of(|p| if !p.local.kids "ui-tree-twisty" else if p.local.expanded "ui-tree-twisty ui-open" else "ui-tree-twisty ui-closed"),
					attr("aria-hidden", "true"),
					Html.on_click(
						|p| {
							id2 = p.local.id
							t = p.shared
							if p.local.kids {
								{ ..p, shared: { ..t, open: if p.local.expanded t.open.keep_if(|o| o != id2) else t.open.append(id2) } }
							} else {
								p
							}
						},
					),
				],
				[],
			),
			el("span", [class("ui-tree-label")], [text_of(|p| p.local.label)]),
		],
	)

# ---------------------------------------------------------------- tests

expect hsv_rgb(0, 100, 100) == (255, 0, 0) and hsv_rgb(120, 100, 50) == (0, 128, 0) and hsv_rgb(210, 0, 100) == (255, 255, 255)
expect rgb_hsv((255, 136, 0)) == (32, 100, 100) and rgb_hsv((0, 0, 0)) == (0, 0, 0)
expect hex_rgb("#3366cc") == Ok((51, 102, 204)) and hex_rgb("#33") == Err(BadHex) and hex_rgb("zz66cc") == Err(BadHex)
expect Ui.color_hex(Ui.color_state("#3366cc")) == "#3366cc" and Ui.color_hex(Ui.color_state("#ff8800")) == "#ff8800"
expect range_at({ min: 0, max: 100, step: 5 }, 150, 200) == 75 and range_at({ min: 0, max: 100, step: 5 }, -20, 200) == 0 and range_key({ min: 0, max: 100, step: 5 }, "PageUp", 70) == 100
expect percent(1, 3) == "33.3" and frac(300, 200, 100) == 100

# Tree: only the children of expanded nodes show; a branch is a node followed by a deeper one.
expect {
	items = [{ id: "a", label: "a", depth: 0 }, { id: "b", label: "b", depth: 1 }, { id: "c", label: "c", depth: 2 }, { id: "d", label: "d", depth: 0 }]
	ids = |open| tree_rows(items, open).map(|r| r.id)
	ids([]) == ["a", "d"] and ids(["a"]) == ["a", "b", "d"] and ids(["a", "b"]) == ["a", "b", "c", "d"] and ids(["b"]) == ["a", "d"]
	and tree_rows(items, ["a"]).map(|r| r.parent) == ["", "a", ""]
}

# Select: the keyboard of the combobox, through a TestHost (the render law holds after each step).
expect {
	SelModel : { s : Ui.Select }
	lens : Lens(SelModel, Ui.Select)
	lens = Lens.new(|m| m.s, |m, f| { s: f(m.s) })
	opts = [{ value: "a", label: "Apple" }, { value: "b", label: "Banana" }, { value: "c", label: "Cherry" }]
	view = Ui.select("s|s", "f", lens, |_| opts)
	key = |h, k| TestHost.fire_on(h, "#f-button", 0, "keydown", k)
	h0 = TestHost.start(view, { s: Ui.select_state("b") })
	h1 = key(h0, "ArrowDown")
	h2 = key(h1, "ArrowDown")
	h3 = key(h2, "Enter")
	h4 = key(key(key(h3, "ArrowUp"), "a"), "Escape")
	h1.model().s.open and h1.model().s.active == "b" and h2.model().s.active == "c" and h3.model().s == { value: "c", open: Bool.False, active: "c" }
	and h4.model().s.value == "c" and !h4.model().s.open
	and [h0, h1, h2, h3, h4].all(|h| h.lawful())
}

# Toasts (step A10): a new toast comes after the others; its close button removes it, and
# `toast_drop` the oldest. Each toast has the transition mark.
expect {
	TModel : { t : Ui.Toasts }
	lens : Lens(TModel, Ui.Toasts)
	lens = Lens.new(|m| m.t, |m, f| { t: f(m.t) })
	h0 = TestHost.start(Ui.toasts("n", lens), { t: Ui.toast(Ui.toast(Ui.toasts_state, "a"), "b") })
	h1 = TestHost.fire_on(h0, "#n-0 .ui-toast-close", 0, "click", "")
	h0.count(".ui-toast") == 2 and h1.count(".ui-toast") == 1 and h1.model().t.items == [{ id: 1, text: "b" }]
	and Ui.toast_drop(h0.model().t).items == [{ id: 1, text: "b" }] and h0.model().t.next == 2
	and h0.html().split_on("data-boink-t=\"css\"").len() == 3
	and h0.lawful() and h1.lawful()
}

# The popups and the dialog (step A10): the select's list, the menu's list, the dialog and its
# backdrop have the transition mark of `Anim.css` (Ui.css gives the motion).
expect {
	PModel : { d : Ui.Dialog, s : Ui.Select, m : Ui.Menu }
	dl : Lens(PModel, Ui.Dialog)
	dl = Lens.new(|m| m.d, |m, f| { ..m, d: f(m.d) })
	sl : Lens(PModel, Ui.Select)
	sl = Lens.new(|m| m.s, |m, f| { ..m, s: f(m.s) })
	ml : Lens(PModel, Ui.Menu)
	ml = Lens.new(|m| m.m, |m, f| { ..m, m: f(m.m) })
	view = el("div", [], [Ui.dialog("d", dl, "T", []), Ui.select("s|s", "s", sl, |_| []), Ui.menu("m", "M", ml, [])])
	html = Html.render(view, { d: { open: Bool.True, back: "" }, s: { value: "", open: Bool.True, active: "" }, m: { open: Bool.True, active: 0 } })
	closed = Html.render(view, { d: Ui.dialog_state, s: Ui.select_state(""), m: Ui.menu_state })
	html.split_on("data-boink-t=\"css\"").len() == 5 and !closed.contains("data-boink-t")
}
