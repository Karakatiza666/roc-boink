# 2. Dependent loads

Sometimes one request needs the answer of another. Here a user has the name of a team, and the page needs the team. The key of one load can wait for another load.

```html
user = users.at(user_id).from(get_user!)
team = teams.at(user.ready()?.team).from(get_team!)
```

`user.ready()` is the user if the user is loaded. If not, the `?` stops the key, and then `team` waits too. It counts as loading, and no request is sent. When the user arrives, the key has a value and the request for the team starts. If the user fails, `team` fails with the same error.

The template awaits only the team. The user loads because the key of the team needs it:

```html
{#await team}
	<p>Loading...</p>
{:then t}
	<p>{t.title} has {t.wins} wins.</p>
{:catch e}
	<p>{Http.message(e)}</p>
{/await}
```

You can also change a cache. Each of these calls returns a new cache, and the handler assigns it like any other field:

```html
<button onclick={|_| teams = team.update(|t| { ..t, wins: t.wins + 1 })}>Add a win</button>
<button onclick={|_| teams = team.reload()} disabled={team.loading()}>Reload the team</button>
<button onclick={|_| teams = teams.invalidate_if(|_| Bool.True)}>Reload every team</button>
```

- `team.update(f)` changes the value in the cache. It sends nothing. Use it to show a change at once while your own request to the server runs.
- `team.reload()` marks the entry as old, so it loads again. The old value stays on the page until the new one is there, and `team.loading()` is true in between.
- `teams.invalidate_if(f)` marks every entry whose key passes `f`. The team on the page loads now, and the others load when you visit them. `teams.invalidate(key)` does it for one key.

Click "Add a win" twice and then "Reload the team". The count goes back to 3, because the server never got the wins. So after a change, the usual order is:

1. `update` the cache.
2. Send the request.
3. `invalidate` the entry, to get the value that the server has.

The guide has this as [a complete task](../../../docs/GUIDE.md#in-a-script-function).

## Try it

- Change `wins` in `www/teams/red.json`, save, and press "Reload the team". Watch the number change with no "Loading..." in between.
- To show the user as well, import `core.Remote`. Write `{#await { user, team }.Remote}` and `{:then p}`, and use `p.user.name` and `p.team.title`. The block waits for both.
- A failed reload keeps the old value and shows nothing. To show the error, add this above the buttons. Then rename `red.json` and reload:

```
{#match team.problem()}
{:case Ok(e)}<p>Not reloaded: {Http.message(e)}</p>
{:case Err(_)}
{/match}
```

Next: [3. Effects](../03-effects)
