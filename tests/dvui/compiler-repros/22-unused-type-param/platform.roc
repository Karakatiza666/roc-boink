platform ""
	requires {
		main : { first : Shop.Cart, view : Shop.Cart -> Str }
	}
	exposes [Shop]
	packages {}
	provides { "roc_app": app_for_host! }
	targets: {
		inputs_dir: "targets/",
		x64musl: {
			inputs: [app],
			output: Archive,
		},
	}

import Shop

app_for_host! : {} => { first : Shop.Cart, view : Box((Shop.Cart -> Str)) }
app_for_host! = |_| { first: main.first, view: Box.box(main.view) }
