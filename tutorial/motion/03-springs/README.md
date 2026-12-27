# 3. Springs

A spring or a tween moves an element that stays in the page to a place that the model picks. For an element that is mounted or removed, use a [transition](../01-transitions). For a spring or a tween, put the moving number in the model. `core.Motion` has both.

```html
<script lang="roc">
import core.Ctx
import core.Motion

Model : { x : Motion.Spring, y : Motion.Tween, right : Bool }

move : Model -> Model
move = |m| {
	to = if m.right 0.0 else 300.0
	{ x: m.x.to(to), y: m.y.to(to), right: !m.right }
}
```

```html
init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {
	x: Motion.spring({ stiffness: 100.0, damping: 8.0 }),
	y: Motion.tween({ duration: 1000 }),
	right: Bool.False,
}
```

```html
	{#if x.moving() or y.moving()}<boink:frame on={|t| { x = x.step(t); y = y.step(t) }} />{/if}

	<button onclick={|_| model = move(model)}>Move</button>
	<p>Spring</p>
	<div style={shift(x.value())}></div>
```

`x.to(300.0)` sets a target. It does not move anything by itself. `<boink:frame>` runs its handler once per screen frame with the time `t`, and `step(t)` moves the value. The `{#if}` removes the subscription when both have arrived, so an idle page does no work. `value()` returns the current position, and `shift` in the file turns that into CSS.

A **tween** has a `duration` and arrives after exactly that time. A **spring** has no duration. It has a `stiffness` (how hard it pulls) and a `damping` (how fast it slows down), and it arrives when it stops. With little damping it passes the target and comes back.

If you change the target half way, both continue from where they are. The tween turns around at once. The spring keeps its speed, so it moves on a little before it turns back.

Boink does not change these movements for people who ask for less motion, because the numbers are yours. Read the setting with `<boink:media>`, and jump with `set` instead of `to`:

```
<boink:media feature="prefers-reduced-motion" on={|v| calm = v == "reduce"} />
<button onclick={|_| if calm { x = x.set(300.0); y = y.set(300.0) } else { model = move(model) }}>Move</button>
```

Here `calm` is a `Bool` field of the model.

## Try it

- Press Move again while the boxes are moving.
- Set `damping: 30.0`. The spring then approaches the target slowly and does not pass it.

Next: [4. Loops](../04-loops)
