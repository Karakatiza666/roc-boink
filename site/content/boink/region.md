---
description: "Format numbers, sizes, dates and times as the user set them, with core.Region."
---

`core.Region` has the formats that the user set on the system: numbers, sizes, dates and times. The host only reports them. Core formats in pure Roc, so a view, a job and an `expect` can format with no host call.

## In a template

`<boink:region>` gives your handler a `Region` at mount, then on each change of the user's settings. Keep it in the model.

```boink
<script lang="roc">
import core.Ctx
import core.Region

Model : { region : Region, size : U64 }

init! : Str, Ctx(Model) => Model
init! = |_, _| { region: Region.default, size: 1234567 }
</script>

<boink:region on={|r| region = r} />
<p>{Region.bytes(region, size)}</p>
```

In a task, `Region.current!(io)` reads the region once.

## Formats

| Call | Example for `de_DE` |
|---|---|
| `Region.integer(r, 1234567)` | `1.234.567` |
| `Region.number(r, 1234.567, 2)` | `1.234,57` |
| `Region.percent(r, 0.256, 1)` | `25,6 %` |
| `Region.bytes(r, 1234567)` | `1,2 MB` |
| `Region.date(r, { year: 2028, month: 5, day: 3 }, Short)` | `03.05.28` |
| `Region.time(r, { hour: 14, minute: 5 })` | `14:05` |
| `Region.local(r, epoch_ms)` | the local date and time of a time, as a record |
| `Region.id(r)` | `de_DE` |
| `Region.first_weekday(r)` | 1 (Monday) to 7 (Sunday) |

`Region.default` has the ISO forms (`2028-05-03`, `14:30`, `1234567.89`). Use it before the host has reported the region.

`Region.local` uses the offset from UTC that the region had when the host reported it. A time on the other side of a change of daylight saving is one hour off.

## Platforms

| Platform | Source | Changes reach `<boink:region>` |
|---|---|---|
| MacOS | The settings of the user (Language & Region) | On a change of the region or the time zone |
| Web | `Intl`, for the first language of the browser | On a change of the languages |

In a spec on macOS, the region is `en_US`. The step `(host-event "region" "de_DE")` picks another one: `en_US`, `de_DE` or `ja_JP`.

On other platforms, `Region.current!` gives `Region.default`. Blitz refuses `<boink:region>`.
