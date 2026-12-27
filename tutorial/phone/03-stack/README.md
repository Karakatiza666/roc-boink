# 3. Stack

A phone app shows one screen at a time and stacks a new one on top. With a `routes/` directory, boink builds that stack for you. Each directory is a URL and its `Page.boink` is the page, as in a routed web app.

`routes/Page.boink`, the first screen:

```html
<boink:title>Notes</boink:title>
<button onclick={|_, ctx| Router.push!(ctx, Route.href(NotesId({ id: 1 })))}>Open note 1</button>
<button onclick={|_, ctx| Router.push!(ctx, Route.href(Compose))}>New note</button>
```

`routes/notes/[id=U64]/Page.boink`, one note:

```html
<boink:title>Note {params.id}</boink:title>
<button onclick={|_| likes = likes + 1}>Likes: {likes}</button>
<button onclick={|_, ctx| Router.push!(ctx, Route.href(NotesId({ id: params.id + 1 })))}>Next note</button>
```

`Router.push!` puts a new screen on the stack. `<boink:title>` is the title in the bar at the top of the screen, and every screen but the first has a Back arrow there. The system's Back also goes one screen back.

The screens below stay as they were. Give note 1 a like, open the next note, then go back: note 1 still has its like.

`routes/compose/Page.boink` opens as a sheet that slides up over the page:

```html
<script lang="roc">
import core.Router
import mobile.Mobile

Model : { draft : Str }

init : {} -> Model
init = |_| { draft: "" }

screen : Mobile.Screen
screen = { present: Sheet }
</script>
```

A `screen` value in the script of a page changes how the page opens. A sheet is still a screen with its own URL, so `Router.push!` opens it and `Router.go!(ctx, -1)` closes it. The user can also drag it down.

The page in `routes/[...path]` shows when no other page matches. See [The native stack on a phone](../../../docs/GUIDE.md#the-native-stack-on-a-phone) and [Sheets and covers](../../../docs/GUIDE.md#sheets-and-covers).

## Try it

- Use `present: HalfSheet`, or `present: Cover`.
- Add `<bar size={Large} />` to the first page for a large title.

Next: [4. Tabs](../04-tabs)
