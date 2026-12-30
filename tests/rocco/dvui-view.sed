# The page of examples/dots or examples/cove of rocconstein as a view of DVUI, which has its own elements
# and attributes. Put the name of the game for @GAME@, then: sed -E -f FILE app.roc. The app keeps its header.
s/"main"/"window"/
/^\t\t"window",/{
	n
	s/\[\]/[attr("title", "@GAME@"), attr("size", "640 480")]/
}
s/"nav"/"column"/
s/el\("div"/el("column"/g
s/el\("(h1|p)"/el("label"/g
s/attr\("style", "[^"]*"\)/attr("css", "width: 640px; height: 360px")/
s/(, )?attr\("(tabindex|autofocus)", "0?"\)//g
s/\[class_of\(.*else "menu"\)\]/[]/
s/attr\("lang", code\), attr_of\(.*"false"\), //
s/^language = \|code, name, it\|/language = |code, name, _|/
