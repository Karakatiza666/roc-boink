## The library of the SSR example: the page and its flags, shared by the client
## (client/app.roc, web) and the server (server/main.roc, basic-webserver).
## `boink gen --target=html examples/ssr/lib` writes Page.roc from Page.boink.
package [Page, Flags, Percent] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}
