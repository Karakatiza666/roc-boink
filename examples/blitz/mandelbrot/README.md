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
| Plain picture | Each pixel coloured on its own, with one sample |

| Part | What it does |
| --- | --- |
| `examples/mandelbrot/explorer` | The model and the tasks, shared with the web app |
| `Mandelbrot.boink` | The page, the same file as the web one |
| GPU kernels (`packages/mandelbrot`) | Draw on the device of the window |
| `core.Worker` | Computes the reference orbit on a job thread |

During a drag or a wheel turn each frame shows what is drawn already at its new place: the last
picture, and the octave levels, grids of finished pixels at steps a power of 2 apart
(`packages/mandelbrot/Levels.roc`). The levels ahead of the motion are drawn beside the frames, in
short pieces, and stay while there is a buffer for them, so a zoom back shows them again. No
frame waits for them: a new part may be coarse, or black for some frames. When the view rests, the pixels on the same points go on from their states, and the
others start. Then more samples of each pixel make its edges smooth (`packages/mandelbrot/Sampler.roc`),
until the next gesture. At the end, three rows of a picture that skipped iterations are solved again with all of them
(`packages/mandelbrot/Check.roc`); where they differ, the view is drawn again without the skips. A reference orbit is kept while it serves the view. A machine with no GPU adapter gets a line of text.
