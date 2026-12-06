import core.View

Page :: [].{
	view : View({})
	# The crash needs the `Each` with its keys function; a `TextOf` alone checks.
	view = Each(|_, _, _| [], Text("x"))
}
