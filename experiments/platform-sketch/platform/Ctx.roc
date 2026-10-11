## Capability handed to a handler. Its `s` is the app Model, so every
## continuation registered through it is typed against the real state.
Ctx(s) := [Ctx].{
	get! : Ctx(s), Str, (Str -> (s -> s)) => {}
	get! = |_, url, k| Http.get!(url, Box.box(|body| Box.box(k(body))))
}

import Http
