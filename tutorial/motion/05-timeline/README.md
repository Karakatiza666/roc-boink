# 5. Time line

`core.Timeline` moves several things with one clock, such as a growing bar and a number that counts up. You can pause, rewind or drag through that clock. It is a play head in the model.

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

`Timeline.new` returns a play head at 0 with a length in milliseconds. `play()` and `reverse()` move it forward or back from where it is, and `seek(ms)` moves it to a position. `<boink:frame>` steps it, as in [lesson 3](../03-springs).

The model does not store the tracks. A track is a list of `(place, value)` keys that the view reads at the play head. Place 0 is the start and place 1 is the end. `keys` goes in a straight line between two keys, so `count` stays at 0 for the first half. `eased` also bends the path between keys with a curve, here `CubicOut`, which starts fast and ends slowly.

Because the view computes the whole picture from the play head, the slider works with no extra code. `head()` gives its position, and dragging it stops the clock and seeks.

As with springs, the setting for less motion does not stop a time line by itself. Use `finish()`, which jumps to the end, instead of `play()`.

All the calls are in [RECIPES, A time line](../../../docs/RECIPES.md#a-time-line-seek-reverse-repeat).

## Try it

- Add a Stop button: `onclick={|_| show = show.stop()}`.
- Play it there and back: `Timeline.new({ duration: 3000, repeat: Times(2), alternate: Bool.True })`, and give the slider `max="6000"`.

Next: [Desktop, 1. Your first window](../../desktop/01-first-window)
