# 11. Testing

The view is a function of the model, so a test needs no window. `boink test` runs on every system, also without a Mac.

```roc
expect {
	page = TestHost.start(view, { count: 0 })
		.fire_on("button", 1, "click", "")
		.fire_on("button", 1, "click", "")
	page.model().count == 2 and page.lawful()
}
```

```sh
boink test app.roc
```

`TestHost.start(view, model)` mounts the view on a model. `fire_on("button", 1, "click", "")` clicks the second button, because the count starts at 0. The buttons are "-" and "+".

`page.model()` is the model after the clicks. `page.lawful()` checks that the updated view equals a view drawn again from the model. [Testing](../../basics/15-testing) explains `TestHost`.

An `expect` cannot run effects, so it cannot fire a handler that takes a `ctx`. Keep your logic in pure handlers and script functions.

A spec is a script that drives the running app. The spec runner is a part of the boink repository, not of the `boink` command, so it cannot run the specs of your own app. See [Specs](../../../site/content/macos/specs.md).

## Try it

- Change `2` to `3` and run the test to see a failure.
- Change the second click to the button 0 and fix the expected count.

Next: [12. A release build](../12-app-bundle)
