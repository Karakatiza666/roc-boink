# 13. Testing

A desktop app has two kinds of test. An `expect` tests the view in Roc, with no window. A **test script** performs the steps of a user on the window that Blitz lays out. The `expect` works as in [Basics, Testing](../../basics/15-testing):

```html
<script lang="roc">
import core.Ctx
import core.TestHost

Model : { count : I64 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { count: 0 }

expect {
	page = TestHost.start(view, { count: 0 }).fire_on("button", 0, "click", "")
	page.html().contains("<p>Count: 1</p>")
}
</script>

<main>
	<boink:title>Counter</boink:title>
	<p>Count: {count}</p>
	<button onclick={|_| count = count + 1}>Add one</button>
</main>
```

The script `test.txt` is a list of steps and expectations:

```
expect title "Counter"
click button
click button
expect text p "Count: 2"
screenshot counter.png
```

Run the first kind, then build the app and run the second:

```sh
boink test app.roc
boink build --opt=dev --output=counter app.roc
./counter --boink-ui test.txt
```

`--boink-ui` runs the script with no window on the screen, so it needs no display and no GPU. `click` and `expect` take a CSS selector. A failed expectation prints a line that starts with `FAIL`, and the app ends with exit status 1.

The same program takes a picture of its real window, which needs a display:

```sh
./counter --boink-screenshot window.png --boink-exit-after 2000
```

## Try it

- Change `Count: 2` to `Count: 3` in `test.txt` and run it again.
- Open `counter.png`, which the `screenshot` step wrote.

Next: [14. A release build](../14-release)
