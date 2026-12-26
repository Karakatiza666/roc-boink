# 5. Time line

Sometimes several things follow one clock: a bar grows, a number counts up, and you want to pause, rewind or drag through it. `core.Timeline` is a play head that lives in the model.

```html
bar : Timeline -> Str
bar = |t| "height: 20px; background: #46c; width: ${whole(t.eased(CubicOut, [(0, 0.0), (1, 300.0)]))}px"

count : Timeline -> Str
count = |t| whole(t.keys([(0.5, 0.0), (1, 1280.0)]))

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { show: Timeline.new({ duration: 3000 }) }
</script>

<main>
	{#if show.moving()}<boink:frame on={|t| show = show.step(t)} />{/if}

	<div style={bar(show)}></div>
	<p>{count(show)} visitors</p>

	<input type="range" min="0" max="3000" value={whole(show.head())} oninput={|e| show = show.stop().seek(F64.from_str(e) ?? 0.0)} />
	<button onclick={|_| show = show.play()}>Play</button>
	<button onclick={|_| show = show.reverse()}>Reverse</button>
</main>
```

`Timeline.new` gives a play head at 0 with a length in milliseconds. `play()` and `reverse()` move it forward or back from where it is, and `seek(ms)` puts it somewhere. `<boink:frame>` steps it, as in [lesson 3](../03-springs).

The tracks are not stored in the model. A track is a list of `(place, value)` keys that the view reads at the play head, where place 0 is the start and 1 the end. `keys` goes in a straight line between two keys, so `count` stays at 0 for the first half. `eased` also bends the way with a curve, here `CubicOut`, which starts fast and ends slowly.

Since the whole picture is computed from the play head, the slider works with no extra code: `head()` gives its position, and dragging it stops the clock and seeks.

As with springs, the setting for less motion does not stop a time line by itself. Use `finish()`, which jumps to the end, in place of `play()`.

All the calls are in [RECIPES, A time line](../../../docs/RECIPES.md#a-time-line-seek-reverse-repeat).

## Try it

- Add a Stop button: `onclick={|_| show = show.stop()}`.
- Play it there and back: `Timeline.new({ duration: 3000, repeat: Times(2), alternate: Bool.True })`, and give the slider `max="6000"`.

Next: [Desktop, 1. Your first window](../../desktop/01-first-window)
