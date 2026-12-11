## The library of the SSR example: the page and its flags, shared by the client
## (client/app.roc, web) and the server (server/main.roc, basic-webserver).
## `boink check` and `boink build` of the client or server compile Page.boink into the app's copy (.boink/<app>/pkg/site/).
package [Page, Flags, Percent] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}
