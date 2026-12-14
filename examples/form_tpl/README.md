# examples/form_tpl

A sign-up form: a `Form` in the model, a `valid` schema that checks its draft, and inputs that bind to the draft. The recipe [Forms](../../docs/RECIPES.md#forms) explains each pattern.

| Part | What it shows |
|---|---|
| Name, email, agree | `bind:` into `signup.draft.*`; a message shows when the field is touched (blur, a choice's change, or a submit) |
| Name check | An async check under `latest!` with a 300 ms debounce: the server says if the name is taken; a newer input cancels the older request |
| Rows | A keyed `{#each}` of rows with `bind:value={r.label}`; a message stays on its row when another row goes |
| Submit | `Form.submit!`: an invalid form sends nothing and moves the focus to the first invalid field; a double click sends one request; `Saved` on success |
| 422 | The server's text shows at the field it names (a row by its key); a field that the user edited while the request was in flight keeps the user's edit |
| Save draft | `Form.save!` sends the draft with no check |

## Run

```sh
tools/zig/zig build host web-apps
node platforms/web/www/serve.mjs 8788 speed       # http://localhost:8788/form_tpl/
```

The dev server answers `/api/names/<name>` (200 for `ann`, else 404), `/api/signup` (422 for an email that contains `taken`), `/api/drafts` and `/api/form-stats`.

## Tests

| File | What |
|---|---|
| `specs/form.scm` | web runner, staged answers: invalid submit, async check, 201, 422 with a row pointer, save draft |
| `specs/form-blitz.scm` | the same form on Blitz, with the focus after an invalid submit |
| `tests/e2e/form_tpl_test.roc` | the browser against the dev server (focus, aborts, double click, unmount) |
