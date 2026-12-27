---
description: "Find the limits of the Boink engine for rows, blocks, depth, animation and caches."
---

Memory sets the number of rows that an app can show. The number of handles that the engine can assign is much larger.

## Rows and blocks

A block is the root, each row and each part that can be mounted and removed.

| Limit | Value |
|---|---|
| Live blocks | 4,294,967,295. One more stops the app with `engine: too many blocks` |
| Rows on the web (wasm32) | About 8 million, at about 470 bytes a row |
| Rows on a native host | The memory of the computer or device, about 0.7 to 0.9 KB a row |
| Node handles | 2^32. A row of 3 nodes allows about 1.4 billion rows. A mount that needs more fails with `engine: too many nodes` |

For a list that has more rows than the screen shows, use [a lazy list](/docs/boink/each#lazy-lists): only the rows in view are mounted.

## Depth

| What | Limit | Past it |
|---|---|---|
| Recursive snippets and components with state | 64 levels | A deeper level shows nothing and has the attribute `data-boink-cap` |
| A view built in Roc (`{@render e}`) | 512 nested elements | The element is left out, and the check build prints a `refused` line |
| Open elements in the browser's HTML parser | 512, including those around a view | Deeper levels of a server-rendered page are lost, and repaired at hydration |

## Sets of writes

The compiler tracks which places each handler writes, so a write refreshes only what reads them.

| What | Limit | Past it |
|---|---|---|
| Path labels of one file | 64 | The file compiles with wider sets. `boink explain` reports this |
| Arms of a handler with their own write sets | 58 | The handler writes one set |

Both limits only reduce speed. The result is the same.

## Animation

| What | Limit |
|---|---|
| Plays started by one batch of changes | 256. A play past the limit goes to its end state at once |
| Text of one animation spec | 64 KiB |
| Frames in a spec | 64 |
| Duration, delay, stagger | 600,000 ms each |

## Loads and files

| What | Limit |
|---|---|
| Entries of a load cache | `keep` is a soft limit. A cache can have up to twice as many entries before it drops the ones that are not shown. `set` and `invalidate` drop none |
| `ctx.read_file!` of a picked file | 256 MiB. Read a range of a larger file |
| Picked files that the host keeps | 64. Release the files that you no longer need |
| Restarts after a crash, on the web | 3 in one page load (the `mount` option `restarts`) |
