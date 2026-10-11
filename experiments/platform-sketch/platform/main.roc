platform ""
	requires {
		[Model : model] for init : Model,
		view : Model -> Node(Model)
	}
	exposes [Node, Ctx]
	packages {}
	provides {
		"roc_init": init_for_host,
		"roc_view": view_for_host,
		"roc_run_handler": run_handler_for_host!,
	}
	hosted { "roc_http_get": Http.get! }

import Node
import Http
import Ctx

init_for_host : {} -> Box(Model)
init_for_host = |_| Box.box(init)

view_for_host : Box(Model) -> Node(Model)
view_for_host = |b| view(Box.unbox(b))

# Host calls the effectful handler with the current model, then applies the
# returned pure transformer to the model that is current at that time.
run_handler_for_host! : Box(Model), Box((Ctx.Ctx(Model) => (Model -> Model))) => Box(Model)
run_handler_for_host! = |b, h| {
	m = Box.unbox(b)
	f = (Box.unbox(h))(Ctx)
	Box.box(f(m))
}
