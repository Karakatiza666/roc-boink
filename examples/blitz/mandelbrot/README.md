# Mandelbrot on Blitz

The deep-zoom Mandelbrot of `examples/mandelbrot`, in a native window.

```sh
scripts/blitz.sh run examples/blitz/mandelbrot/app.roc
```

| Input | Action |
| --- | --- |
| Drag | Pan |
| Wheel | Zoom about the pointer |
| Zoom in, Zoom out, Home, Sea horses, Deep | Fixed views |

| Part | What it does |
| --- | --- |
| `examples/mandelbrot/explorer` | The model and the tasks, shared with the web app |
| `Mandelbrot.boink` | The page, the same file as the web one |
| GPU kernels (`packages/mandelbrot`) | Draw on the device of the window, coarse first |
| `core.Worker` | Computes the reference orbit on a job thread |

A new view cancels the old render. A reference orbit is kept while it serves the view. A machine
with no GPU adapter gets a line of text.

A pan draws the whole picture again. The recompute of only the uncovered strip is not built.
