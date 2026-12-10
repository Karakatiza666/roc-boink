app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import dvui.Dvui
import core.View
import core.Ctx
import "tw.css" as tw : Str

# CSS M2: a wide sample of Tailwind v4 utilities and variants on desktop widgets, through
# the general CSS path (tw.css: Tailwind's output for app.css, which scans this file).
# tests/dvui/scripts/tailwind.scm checks the computed looks and lists, with `checks`,
# exactly the check lines the unsupported utilities give (docs/gpu/styling-css.md 8).
# Layout utilities (margins, `space-*`, `absolute`, insets) are left to the layout tests.
Model : { on : Bool, dark : Bool, more : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { on: False, dark: False, more: False }

view : View(Model)
view =
	Dvui.window(
		[Dvui.stylesheet(tw), Dvui.class_of(|m| if (m.dark) "dark" else ""), Dvui.title("Tailwind"), Dvui.size(640, 900)],
		[
			Dvui.column(
				[Dvui.id("page"), Dvui.class("flex flex-col p-2 gap-y-1 bg-white dark:bg-slate-900 text-slate-800 dark:text-white")],
				[
					# Spacing, sizing, flex.
					Dvui.row(
						[Dvui.id("bar"), Dvui.class("flex flex-row items-center justify-between gap-x-4 px-4 py-1 pt-3 pb-2 w-full min-w-0 max-w-md")],
						[
							Dvui.label([Dvui.id("grow"), Dvui.class("grow shrink-0 basis-1/2 self-center")], [Dvui.text("grow")]),
							Dvui.label([Dvui.class("flex-none w-64 h-8 size-4")], [Dvui.text("sized")]),
							Dvui.label([Dvui.class("flex-auto w-[120px] min-h-0 max-h-96")], [Dvui.text("arbitrary")]),
						],
					),
					Dvui.row([Dvui.class("flex justify-center items-start")], [Dvui.label([Dvui.class("ps-2 pe-2 pr-1 pl-6")], [Dvui.text("logical padding")])]),
					Dvui.row([Dvui.class("flex justify-end items-end")], [Dvui.label([], [Dvui.text("end")])]),
					Dvui.row([Dvui.class("flex justify-evenly items-stretch")], [Dvui.label([], [Dvui.text("evenly")])]),
					# Text.
					Dvui.label([Dvui.class("text-xl text-center leading-6")], [Dvui.text("text-xl")]),
					Dvui.label([Dvui.class("text-2xl text-right truncate")], [Dvui.text("text-2xl")]),
					Dvui.label([Dvui.class("whitespace-nowrap break-words font-mono text-[13px]")], [Dvui.text("mono")]),
					# Colours: palette (oklch), opacity modifiers (color-mix), arbitrary, roles.
					Dvui.row(
						[Dvui.class("flex gap-2")],
						[
							Dvui.label([Dvui.id("sky"), Dvui.class("bg-sky-500 text-white")], [Dvui.text("sky")]),
							Dvui.label([Dvui.id("half"), Dvui.class("bg-black/50 text-emerald-700")], [Dvui.text("black/50")]),
							Dvui.label([Dvui.id("red20"), Dvui.class("bg-red-500/20 text-slate-500")], [Dvui.text("red/20")]),
							Dvui.label([Dvui.id("orange"), Dvui.class("bg-[#ff8800] text-black")], [Dvui.text("#ff8800")]),
							Dvui.label([Dvui.id("amber"), Dvui.class("bg-amber-100 bg-transparent")], [Dvui.text("transparent")]),
							Dvui.label([Dvui.id("current"), Dvui.class("bg-current text-red-500")], [Dvui.text("current")]),
							Dvui.label([Dvui.id("role"), Dvui.class("bg-primary/20 text-primary")], [Dvui.text("role/20")]),
						],
					),
					# Borders, radii, shadows, rings, opacity.
					Dvui.row(
						[Dvui.class("flex gap-2 p-2")],
						[
							Dvui.label([Dvui.id("b2"), Dvui.class("border-2 border-slate-200 rounded-lg")], [Dvui.text("border-2")]),
							Dvui.label([Dvui.id("pill"), Dvui.class("border rounded-full px-2")], [Dvui.text("pill")]),
							Dvui.label([Dvui.id("shadow"), Dvui.class("shadow-md rounded-xl")], [Dvui.text("shadow-md")]),
							Dvui.label([Dvui.id("shadowlg"), Dvui.class("shadow-lg shadow-red-500/50")], [Dvui.text("shadow-lg")]),
							Dvui.label([Dvui.id("ring"), Dvui.class("ring-2 ring-primary rounded")], [Dvui.text("ring-2")]),
							Dvui.label([Dvui.id("faded"), Dvui.class("opacity-50 shadow-none border-none rounded-none")], [Dvui.text("opacity-50")]),
						],
					),
					# States and variants.
					Dvui.row(
						[Dvui.class("flex gap-2")],
						[
							Dvui.button([Dvui.id("btn"), Dvui.class("px-3 py-1 rounded bg-slate-100 hover:bg-slate-200 active:bg-slate-300 focus-visible:ring-2 cursor-pointer select-none transition-colors duration-200 ease-in-out")], [Dvui.text("button")]),
							Dvui.button([Dvui.id("off"), Dvui.class("px-3 rounded disabled:opacity-50 disabled:cursor-not-allowed"), Dvui.disabled_of(|_| Bool.True)], [Dvui.text("disabled")]),
							Dvui.checkbox([Dvui.id("peer"), Dvui.class("peer accent-primary"), Dvui.checked_of(|m| m.on), Dvui.on_toggle(|b, m| { ..m, on: b })], []),
							Dvui.label([Dvui.id("peerlabel"), Dvui.class("peer-checked:text-primary")], [Dvui.text("peer-checked")]),
							Dvui.button([Dvui.id("dark"), Dvui.class("px-2 rounded border border-slate-200 dark:border-slate-700"), Dvui.on_click(|m| { ..m, dark: !m.dark })], [Dvui.text("dark")]),
						],
					),
					Dvui.text_input([Dvui.id("field"), Dvui.class("px-2 border border-slate-200 rounded placeholder:text-slate-400 focus:outline-none focus:ring-primary"), Dvui.placeholder("type")]),
					# Breakpoints and media (the window is 640 wide: sm and md hold, lg does not).
					Dvui.label([Dvui.id("md"), Dvui.class("md:p-8 lg:flex-row sm:text-sm max-md:hidden motion-reduce:transition-none")], [Dvui.text("breakpoints")]),
					Dvui.separator({}),
					# Approximated or unsupported on the desktop: each gives a check line when it wins
					# (shown after `more`, so the script's `checks` line comes first).
					Dvui.button([Dvui.id("more"), Dvui.on_click(|m| { ..m, more: True })], [Dvui.text("more")]),
					Dvui.show(
						|m| m.more,
						Dvui.column(
							[Dvui.class("flex flex-col")],
							[
								Dvui.label([Dvui.id("xs"), Dvui.class("text-xs font-light")], [Dvui.text("text-xs")]),
								Dvui.label([Dvui.id("base"), Dvui.class("text-base font-medium leading-tight")], [Dvui.text("text-base")]),
								Dvui.label([Dvui.id("lg"), Dvui.class("text-lg font-semibold italic underline")], [Dvui.text("text-lg")]),
								Dvui.label([Dvui.id("upper"), Dvui.class("uppercase tracking-wide")], [Dvui.text("uppercase")]),
								Dvui.label([Dvui.id("rotate"), Dvui.class("rotate-45 scale-95")], [Dvui.text("transform")]),
								Dvui.label([Dvui.id("gradient"), Dvui.class("bg-linear-to-r from-sky-500 to-indigo-500")], [Dvui.text("gradient")]),
								Dvui.label([Dvui.id("blur"), Dvui.class("backdrop-blur")], [Dvui.text("backdrop")]),
								Dvui.label([Dvui.id("spin"), Dvui.class("animate-spin")], [Dvui.text("spin")]),
								Dvui.label([Dvui.id("clamp"), Dvui.class("line-clamp-2 overflow-hidden")], [Dvui.text("line-clamp")]),
								Dvui.label([Dvui.id("dashed"), Dvui.class("border-dashed border-b-2")], [Dvui.text("dashed")]),
								Dvui.column(
									[Dvui.id("list"), Dvui.class("flex flex-col gap-2 divide-y divide-slate-200")],
									[
										Dvui.label([Dvui.class("first:pt-0 odd:bg-slate-50")], [Dvui.text("one")]),
										Dvui.label([Dvui.class("even:bg-white")], [Dvui.text("two")]),
										Dvui.label([Dvui.class("last:border-0")], [Dvui.text("three")]),
									],
								),
							],
						),
					),
					Dvui.label([Dvui.id("hidden"), Dvui.class("hidden")], [Dvui.text("hidden")]),
					Dvui.label([Dvui.id("invisible"), Dvui.class("invisible")], [Dvui.text("invisible")]),
				],
			),
		],
	)
