# 1. Public script

A component often owns the shape of its data: what a card holds, and what a new card looks like. The page needs both. `<script public>` is how a file shares them.

`Card.boink`:

```html
<script lang="roc" component>
Binds : { card : Counted }

step : U64
step = 1
</script>

<script public lang="roc">
Counted : { name : Str, count : U64 }

empty : Str -> Counted
empty = |name| { name, count: 0 }
</script>

<p>
	<button onclick={|_| card.count = card.count + step}>{card.name}: {card.count}</button>
</p>
```

`Page.boink` uses both names:

```html
<script lang="roc">
import core.Ctx
import Card

Model : { tea : Card.Counted, coffee : Card.Counted }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { tea: Card.empty("Tea"), coffee: Card.empty("Coffee") }
</script>
```

A file can have two script blocks. What is in `<script public>` can be used from other files, with the file name in front: `Card.Counted`, `Card.empty`. What is in `<script>` is private, like `step` here. Inside `Card.boink` both blocks see each other with no prefix.

Some names are read by boink itself and need no `public`: `Binds` and `Props` in a component, `Model` and `init!` in the page. They stay in `<script>`.

The full rules are in [GUIDE.md](../../../docs/GUIDE.md#script-blocks-what-is-public).

## Try it

- Change the button in `Page.boink` to `{|_| tea.count = Card.step}` and run `boink check app.roc`. The error says that `step` is private, and where to move it.
- Move `empty` from `<script public>` to `<script>` and check again.

Next: [2. List edits](../02-list-edits)
