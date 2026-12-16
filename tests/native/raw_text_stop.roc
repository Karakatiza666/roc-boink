# RX1 (docs/BOINK_SPECS.md "Raw text"): a raw text element (`style`, `script`) takes text
# children only. A slot or an element there has no node of its own (the HTML parser reads the
# content as one text), so the view stops where it is rendered or lowered (`View.raw_hole`).
# This program must crash in `View.render` with that message (raw_text_stop.code holds its
# exit code); a view that renders prints a line and exits 0.
app [main!] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
}

import pf.Stdout
import html.Html exposing [el, show, text, text_of]
import core.View

main! = |args| {
	# The tag from the arguments, so the compiler cannot build the view before the run.
	tag = if (args.len() > 5) "p" else "style"
	view : View(Str)
	view = el(tag, [], [text("a"), show(|m| m != "", text_of(|m| m))])
	Stdout.line!("built: ${View.render(view, "x")}")
}
