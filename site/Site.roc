## Where the site is. This is the one place with the base path: Build.roc, the templates and
## build.mjs (for `shell.html`) read it here.
Site :: {}.{
	base : Str
	base = "/roc-boink"

	origin : Str
	origin = "https://karakatiza666.github.io"

	repo : Str
	repo = "https://github.com/Karakatiza666/roc-boink"

	## The URL of a path of the site: `/docs/boink/each` is `/roc-boink/docs/boink/each`.
	url : Str -> Str
	url = |path| "${Site.base}${path}"
}
