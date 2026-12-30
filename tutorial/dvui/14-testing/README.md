# 14. Testing

`expect` and `boink test` test your Roc functions, as in [Basics, 15. Testing](../../basics/15-testing). A test script tests the app itself: it clicks, types and checks what the elements show. The test runner is inside every DVUI program, so you need no other tool.

The app is a counter. Its elements have an `id`, which the script uses to find them:

```html
<row pad="16" gap="8" align="center">
	<button id="dec" onclick={|_| count = count - 1}>-</button>
	<label id="count">{count}</label>
	<button id="inc" onclick={|_| count = count + 1}>+</button>
</row>
```

`test.txt` has one step on each line:

```
# Two clicks up, one click down.
expect text #count "0"
click #inc
click #inc
expect text #count "2"
click #dec
expect text #count "1"
expect model = "{ count: 1 }"
```

`#inc` finds the element with `id="inc"`. `click` acts as the user, `expect text` checks the text of an element, and `expect model` checks the model. Other steps include `type #name "Ada"` and `toggle #done`.

Copy `test.txt` to your project as in [lesson 1](../01-first-window). Then build the program and run the script:

```sh
boink build --output=my-app app.roc
./my-app --boink-test test.txt
```

The program prints `ok` for each step and `PASS` at the end. This script opens no window, so it also runs on a computer with no display.

## Steps that need the window

The steps `screenshot`, `idle`, `close`, `focus` and `expect title` need a window. A script with one of them runs in a real window, and needs a display. End such a script with `close`, or the window stays open until the test reaches its time limit. To save a picture of the window, add these lines:

```
screenshot "counter.png"
close
```

For more steps, such as tests with time and HTTP, see [Test scripts](../../../site/content/dvui/testing.md).

## Try it

- Change `"2"` to `"3"` and run the script. It stops at that line and prints `expected "3", got "2"`.
- Add the two lines of `screenshot` and `close` at the end, then open `counter.png`.
- Add `expect title "Counter"` before `screenshot`.

Next: [15. Release](../15-release)
