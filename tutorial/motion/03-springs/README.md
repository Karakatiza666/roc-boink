# 3. Springs

A play from `in:` or `out:` belongs to an element that comes or goes. To move something that stays, to a place that the model picks, put the moving number in the model. `core.Motion` has two ways to move it.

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

`x.to(300.0)` sets a target. It does not move anything yet. `<boink:frame>` runs its handler once per screen frame with the time `t`, and `step(t)` moves the value. The `{#if}` removes the subscription when both have arrived, so an idle page does no work. `value()` is where it is now, and `shift` in the file turns that into CSS.

A **tween** has a `duration`: it arrives after exactly that time. A **spring** has none. It has a `stiffness` (how hard it pulls) and a `damping` (how fast it calms down), and it arrives when it has come to rest. With little damping it shoots past the target and comes back.

Change your mind half way and both go on from where they are. The tween turns around at once. The spring keeps its speed, so it carries on a little before it swings back.

Boink does not slow these down for people who ask for less motion, because they are your numbers. Read the setting with `<boink:media>`, and jump with `set` in place of `to`:

```
<boink:media feature="prefers-reduced-motion" on={|v| calm = v == "reduce"} />
<button onclick={|_| if calm { x = x.set(300.0); y = y.set(300.0) } else { model = move(model) }}>Move</button>
```

Here `calm` is a `Bool` field of the model.

## Try it

- Press Move again while the boxes are under way.
- Set `damping: 30.0`. The spring now creeps up to the target without passing it.

Next: [4. Loops](../04-loops)
