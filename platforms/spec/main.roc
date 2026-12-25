platform ""
	requires {
		[Model : model] for main : App(model)
	}
	exposes [Task, WebSocket]
	packages {
		# The same core as the app (one nominal `View` and `Ctx`).
		core: "../../packages/core/main.roc",
		roc: "nightly-2026-12-16-0107675",
		# The spec language and the native runner (`Native.run!`).
		spec: "../../packages/spec/main.roc",
		# roc-websocket, for `WebSocket`'s types (the web platform's URL).
		ws: "https://github.com/Karakatiza666/roc-websocket/releases/download/0.0.9/6x7K92Jb2rHE9oVei1DSqTwfjNm9UBwzF2ewEkpBKH62.tar.zst",
	}
	provides {
		"roc_spec_main": main_for_host!,
	}
	hosted {
		"roc_arg": Host.arg!,
		"roc_cell_put": Host.cell_put!,
		"roc_cell_take": Host.cell_take!,
		"roc_print": Host.print!,
		"roc_read": Host.read!,
	}
	targets: {
		inputs_dir: "targets/",
		x64glibc: {
			inputs: [app],
			output: Archive,
		},
	}

import core.App
import core.View
import core.Ctx
import core.TestHost
import spec.Native
import Host
import Task
import WebSocket

# The test-only spec platform (docs/BOINK_SPECS.md 16): a web app built with
# `roc build --replace-dep ./platforms/web/main.roc ./platforms/spec/main.roc`
# runs its specs natively on TestHost with effects (`Native.run!`). The app gives
# `main : App(Model)`, as on the web; this platform reads `main.init!` and `main.view`, not
# `ops` or `keep`. No release build names this platform. The host (host/main.zig) gives
# the cell: slot 0 holds the sends not yet taken, slot 1 the runner's state while a task runs.
# Each slot is read and written at one type here, so the unchecked box types
# of `Host.cell_take!` stay right.

Sent : TestHost.Sent(Model)

record! : Sent => {}
record! = |x| {
	sent : List(Sent)
	sent = Box.unbox(Host.cell_take!(Host.Slot.Slot(0)))
	Host.cell_put!(0, Box.box(sent.append(x)))
}

drain! : {} => List(Sent)
drain! = |{}| {
	sent : List(Sent)
	sent = Box.unbox(Host.cell_take!(Host.Slot.Slot(0)))
	empty : List(Sent)
	empty = []
	Host.cell_put!(0, Box.box(empty))
	sent
}

hold! : Native.Held(Model) => {}
hold! = |held| Host.cell_put!(1, Box.box(held))

release! : {} => Native.Held(Model)
release! = |{}| Box.unbox(Host.cell_take!(Host.Slot.Slot(1)))

cell : Native.Cell(Model)
cell = { record!, drain!, hold!, release! }

## Run the spec files named on the command line (`count` of them), print the
## verdict lines of each (docs/BOINK_SPECS.md 3.4). Gives 1 when one failed.
main_for_host! : U32 => I32
main_for_host! = |count| {
	empty : List(Sent)
	empty = []
	Host.cell_put!(0, Box.box(empty))
	var $failed = 0.I32
	var $i = 0.U32
	while $i < count {
		report = Native.run!(Host.read!(Host.arg!($i)), main.view, |ctx| (main.init!)("", ctx), cell)
		Host.print!(Native.text(report))
		if !report.ok {
			$failed = 1
		}
		$i = $i + 1
	}
	$failed
}
