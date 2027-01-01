platform ""
	requires {
		[Model : model] for main : App(model)
	}
	exposes [Task, WebSocket]
	packages {
		# The same core as the app (one nominal `View` and `Ctx`).
		core: "../../packages/core/main.roc",
		roc: "nightly-2026-12-31-c54e76d",
		# roc-websocket, for `WebSocket`'s types (main.roc's URL).
		ws: "https://github.com/Karakatiza666/roc-websocket/releases/download/0.0.9/6x7K92Jb2rHE9oVei1DSqTwfjNm9UBwzF2ewEkpBKH62.tar.zst",
	}
	provides {
		# The name that the plugin platform's host calls.
		"roc_plugin_main": main_for_host!,
	}
	hosted {
		"roc_access": Host.access!,
		"roc_call": Host.call!,
		"roc_cancel": Host.cancel!,
		"roc_close_modal": Host.close_modal!,
		"roc_edit": Host.edit!,
		"roc_game": Host.game!,
		"roc_log": Host.log!,
		"roc_port": Host.port!,
		"roc_read_line": ExportHost.read_line!,
		"roc_settle": Host.settle!,
		"roc_show_modal": Host.show_modal!,
		"roc_spawn": Host.spawn!,
		"roc_take": Host.take!,
		"roc_task": Host.task!,
		"roc_timer": Host.timer!,
		"roc_wait": Host.wait!,
		"roc_write_line": ExportHost.write_line!,
	}
	targets: {
		inputs_dir: "targets/export/",
		# The plugin platform's host (`zig build export-host`): no C library, one executable.
		# The targets and inputs are those of platforms/plugin/main.roc.
		x64musl: {
			inputs: ["libhost.a", app],
			output: Exe,
		},
		arm64musl: {
			inputs: ["libhost.a", app],
			output: Exe,
		},
		x64mac: {
			inputs: ["libhost.a", app],
			output: Exe,
		},
		arm64mac: {
			inputs: ["libhost.a", app],
			output: Exe,
		},
		x64win: {
			inputs: ["libhost.a", app, "kernel32.lib"],
			output: Exe,
		},
	}

import core.App
import core.View
import core.Ctx
import ExportHost
import Host
import Task
import WebSocket

# The export platform (docs/design/static-export-design.md 7.1): a web app built on it with
# `boink build --export` is a program that renders the app's pages for `boink build`. The app's
# source does not change: the platform takes the same `main : App(Model)` and has the web
# platform's modules. It reads `main.init!`, `main.view` and `main.export`, not `ops`.
#
# One JSON object a line, until the end of the input:
#
# | Request                            | Reply                                                |
# |------------------------------------|------------------------------------------------------|
# | `{"op":"pages"}`                   | `{"ok":true,"pages":[{"url":"/docs/x","page":"routes/docs/[slug]","value":"{ slug: \"x\" }","opens":"routes/docs/[slug]"}]}` (core `App.export`) |
# | `{"op":"render","url":"/docs/x"}`  | `{"ok":true,"title":"..","head":"..","body":".."}`   |
# | the same, and a guard redirects    | `{"ok":true,"moved":"/login"}`, and nothing of the page |
# | `{"op":"not_found","url":"/404"}`  | as `render`: the not-found page, as `404.html` shows it |
# | anything else                      | `{"ok":false,"error":".."}`                          |
# | a request that crashes             | `{"ok":false,"crash":".."}`, then the program ends (exit 3) |
#
# The URLs have no base path (`Web.base`). `title` is plain text: escape it in HTML.

Request : { op : Str }

RenderRequest : { url : Str }

main_for_host! : U32 => I32
main_for_host! = |_version| {
	var $done = Bool.False
	while !$done {
		line = ExportHost.read_line!({})
		if line == "" {
			$done = Bool.True
		} else {
			req : Try(Request, _)
			req = Encoding.Json.parse(line)
			match req {
				Ok({ op: "pages" }) => ExportHost.write_line!(Encoding.Json.to_str({ ok: Bool.True, pages: pages({}) }))
				Ok({ op: "render" }) => ExportHost.write_line!(render!(line, ""))
				Ok({ op: "not_found" }) => ExportHost.write_line!(render!(line, " 404"))
				Ok({ op }) => ExportHost.write_line!(failed("The export program has no request `${op}`."))
				Err(_) => ExportHost.write_line!(failed("The export program cannot read the request: it is not a JSON object with an `op`."))
			}
		}
	}
	0
}

failed : Str -> Str
failed = |text| Encoding.Json.to_str({ ok: Bool.False, error: text })

## The pages. An app with no `routes/` is one page.
pages : {} -> List({ url : Str, page : Str, value : Str, opens : Str })
pages = |{}|
	match main.?export {
		Ok(e) => (e.pages)({})
		Err(MissingField) => [{ url: "/", page: "", value: "", opens: "" }]
	}

## The page of a URL, as a server renders it: the first model, whose effects do nothing, then
## one render. The verdict of the guards comes first, so a page that they hide is not rendered.
## `mark`: " 404" for a page of `404.html`, as the boot writes it after the history index.
render! : Str, Str => Str
render! = |line, mark| {
	parsed : Try(RenderRequest, _)
	parsed = Encoding.Json.parse(line)
	match parsed {
		Err(_) => failed("The export program cannot read the `render` request: it has no `url`.")
		Ok({ url }) => {
			# The flags of the boot (zig/boink/src/site.zig `bootText`): the URL and the history
			# index, or nothing for an app with no `routes/`.
			flags =
				match main.?export {
					Ok(_) => "${url}\n0${mark}"
					Err(MissingField) => ""
				}
			model = (main.init!)(flags, Ctx.none({}))
			moved =
				match main.?export {
					Ok(e) => (e.moved)(model)
					Err(MissingField) => ""
				}
			if moved != "" {
				Encoding.Json.to_str({ ok: Bool.True, moved })
			} else {
				Encoding.Json.to_str({
					ok: Bool.True,
					title: View.title_of(main.view, model),
					# The tags of `<boink:head>`: HTML, escaped.
					head: View.head_of(main.view, model),
					body: View.render_page(main.view, model),
				})
			}
		}
	}
}
