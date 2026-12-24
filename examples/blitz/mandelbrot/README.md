# Mandelbrot on Blitz

The deep-zoom Mandelbrot of `examples/mandelbrot`, in a native window.

```sh
scripts/blitz.sh run examples/blitz/mandelbrot/app.roc
```

| Input | Action |
| --- | --- |
| Drag | Pan; let go while moving and it goes on for a while |
| Wheel | Zoom about the pointer, in a short glide |
| Zoom in, Zoom out, Home, Sea horses, Deep | Fixed views |

| Part | What it does |
| --- | --- |
| `examples/mandelbrot/explorer` | The model and the tasks, shared with the web app |
| `Mandelbrot.boink` | The page, the same file as the web one |
| GPU kernels (`packages/mandelbrot`) | Draw on the device of the window |
| `core.Worker` | Computes the reference orbit on a job thread |

During a drag or a wheel turn each frame shows the old picture at its new place and a coarse sketch
of the rest, which is drawn beside the frames: a new part may be black for some of them, and no
frame waits for it. When the view rests, the pixels on the same points go on from their states, and the
others start. A reference orbit is kept while it serves the view. A machine with no GPU adapter gets a line of text.
