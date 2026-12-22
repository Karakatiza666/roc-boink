# An app on Boink 9.9.9. A comment with a URL: "https://example.com/not-a-row.tar.zst"
# ui: "https://github.com/example/repo/releases/download/9.9.9/fake-web-BBBB.tar.zst"
app [Model, main] {
	pf: platform "https://github.com/example/repo/releases/download/9.9.9/fake-web-BBBB.tar.zst",
	core: "https://github.com/example/repo/releases/download/9.9.9/fake-core-AAAA.tar.zst",
	roc: "nightly-2000-01-01-abcdef0",
}
