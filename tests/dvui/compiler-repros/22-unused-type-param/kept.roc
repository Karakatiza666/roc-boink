app [main] { pf: platform "./kept_platform.roc" }

main = {
	handles: { owner: Nobody },
	parts: { owner: Nobody },
	view: |_| "handles",
	part_view: |_| "parts",
}
