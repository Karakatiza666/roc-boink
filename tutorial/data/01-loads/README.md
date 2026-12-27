# 1. Loads

This lesson shows how a load keeps the answers of a server, so that the page does not request them again. `{#await}` on a task drops its result when the block starts again. So if you go to another user and back, the page sends the request a second time. A **load** keeps its answers in the model, so going back shows the value at once.

`Page.boink` declares the cache, the function that fills it, and the load:

```html
User : { name : Str, job : Str }

Model : { user_id : U64, users : Loaded(U64, User, Http.Error) }

get_user! : U64, Io({}) => Try(User, Http.Error)
get_user! = |id, io| {
	io.sleep!(800)?
	Http.get("/users/${id.to_str()}.json").send!(io, Http.as_json({}))
}

user = users.at(user_id).from(get_user!)
```

`users` is a field of the model. It is a cache, and its type names three things: the key (`U64`, an id), the value (`User`) and the error. `Loaded.empty` in `init!` makes it. Its `keep` is about how many answers stay, and `max_age` is how many milliseconds an answer stays fresh.

`get_user!` gets a key and an `io`, and requests the user from the server. `Http.as_json({})` reads the JSON of the answer as a `User`. You do not write a parser, because the type states what the JSON must contain. The `sleep!` makes the wait long enough to see.

The last line is the load. Read it as "the entry `user_id` of `users`, from `get_user!`".

```html
{#await user}
	<p>Loading...</p>
{:then u}
	<p>{u.name} is a {u.job}.</p>
{:catch e}
	<p>{Http.message(e)}</p>
{/await}
```

The block looks like the one in [Await](../../basics/13-await), but it gets the name of a load and not a function. While it is on the page, it keeps that entry loaded. The line in the script starts nothing by itself.

Click User 2, wait, and click User 1. The first visit to User 2 shows "Loading...". The way back to User 1 does not, because Ann is still in the cache. There is no User 4, so that button shows the error.

`boink dev` cannot keep a model with this cache when you save a file, so here the page starts again from `init!`.

The files in `www/users` take the place of a server. The full rules are in the guide, [Loads and the cache](../../../docs/GUIDE.md#loads-and-the-cache).

## Try it

- Open the Network tab of the browser's developer tools and go from user to user. Each user is one request.
- Set `max_age` to `2_000` and come back to a user after more than two seconds. The old value shows at once, and Boink sends a new request in the background.
- To load the next user early, add `next = users.at(user_id + 1).from(get_user!)` below `user`. Then add `{@load next}` inside `<main>`. Wait a moment and click User 2. It shows at once.

Next: [2. Dependent loads](../02-dependent-loads)
