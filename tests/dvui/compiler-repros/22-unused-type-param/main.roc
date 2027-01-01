app [main] { pf: platform "./platform.roc" }

main = {
	first: { owner: Nobody },
	view: |_| "a cart",
}
