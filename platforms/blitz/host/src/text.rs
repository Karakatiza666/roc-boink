//! `core.TextRaster` (kind 149; packages/core/TextRaster.roc has the wire), as
//! platforms/web/www/text.js: the text is shaped by parley with the platform's fonts, drawn by
//! vello_cpu, and the pictures are packed into one sheet, which `libboink_media` keeps as a file.
//! A thread of its own draws, so that a large sheet does not stop the frames. It takes one request
//! at a time.

use crate::completion::{Completion, Queue, Waiter};
use blitz_dom::FontContext;
use parley::{FontFamily, FontWeight, LayoutContext, PositionedLayoutItem, StyleProperty};
use std::collections::HashMap;
use std::sync::mpsc::{Sender, channel};
use std::sync::{Arc, Mutex, OnceLock};
use vello_cpu::{Pixmap, RenderContext, Resources};

/// Limits of one sheet.
const MAX_SIDE: u32 = 8192;
const MAX_PIXELS: u64 = 1 << 24;
const FAR: f64 = 1e20;

/// What one request asks for.
pub enum Job {
    /// Give the bytes of a font the name `family`.
    Font { family: String, bytes: Vec<u8> },
    Raster { family: String, weight: f32, px: u32, spread: u32, colour: bool, texts: Vec<String> },
}

/// An answer: a status with a text, or a sheet and the pixels of its file.
pub enum Done {
    Status(u16, String),
    Sheet { sheet: Vec<u8>, pixels: Vec<u8> },
}

type Request = (Job, Waiter, Queue);

static THREAD: OnceLock<Option<Sender<Request>>> = OnceLock::new();
/// The finished requests by waiting task.
static RESULTS: Mutex<Option<HashMap<u64, Done>>> = Mutex::new(None);

fn lock<T>(m: &Mutex<T>) -> std::sync::MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}

/// Draw `job` and wake `w`. False: there is no thread.
pub fn start(job: Job, w: Waiter, q: Queue) -> bool {
    let thread = THREAD.get_or_init(|| {
        let (send, receive) = channel::<Request>();
        std::thread::Builder::new()
            .name("boink-text".into())
            .spawn(move || {
                let mut raster = Raster::new();
                for (job, w, q) in receive {
                    let done = raster.run(job);
                    lock(&RESULTS).get_or_insert_with(HashMap::new).insert(w.task, done);
                    q.push(Completion::new(w, 200, 0, Vec::new(), Vec::new()));
                }
            })
            .ok()
            .map(|_| send)
    });
    thread.as_ref().is_some_and(|t| t.send((job, w, q)).is_ok())
}

/// The result for the task `id`.
pub fn take(id: u64) -> Option<Done> {
    lock(&RESULTS).as_mut()?.remove(&id)
}

struct Glyph {
    /// The pixels of the box, one byte each, or four (straight alpha).
    pixels: Vec<u8>,
    w: u32,
    h: u32,
    x: u32,
    y: u32,
    left: i32,
    top: i32,
    advance: f32,
}

struct Raster {
    fonts: FontContext,
    layouts: LayoutContext<[u8; 4]>,
    canvas: Option<(RenderContext, Pixmap)>,
    resources: Resources,
}

impl Raster {
    fn new() -> Raster {
        Raster { fonts: crate::fonts::context(crate::fonts::Fonts::for_window()), layouts: LayoutContext::new(), canvas: None, resources: Resources::new() }
    }

    fn run(&mut self, job: Job) -> Done {
        match job {
            Job::Font { family, bytes } => {
                let info = parley::fontique::FontInfoOverride { family_name: Some(&family), ..Default::default() };
                let added = self.fonts.collection.register_fonts(parley::fontique::Blob::new(Arc::new(bytes)), Some(info));
                if added.is_empty() { Done::Status(9, "font: not a font".into()) } else { Done::Status(200, String::new()) }
            }
            Job::Raster { family, weight, px, spread, colour, texts } => match self.sheet(&family, weight, px, spread, colour, &texts) {
                Ok(done) => done,
                Err((status, why)) => Done::Status(status, why),
            },
        }
    }

    /// The layout of one line.
    fn layout(&mut self, family: &str, weight: f32, px: u32, text: &str) -> parley::Layout<[u8; 4]> {
        let mut b = self.layouts.ranged_builder(&mut self.fonts, text, 1.0, false);
        b.push_default(StyleProperty::FontFamily(FontFamily::Source(family.into())));
        b.push_default(StyleProperty::FontWeight(FontWeight::new(weight)));
        b.push_default(StyleProperty::FontSize(px as f32));
        let mut layout = b.build(text);
        layout.break_all_lines(None);
        layout
    }

    /// The ascent and descent of the first font of the list.
    fn metrics(&mut self, family: &str, weight: f32, px: u32) -> (f32, f32) {
        let layout = self.layout(family, weight, px, "x");
        let metrics = layout.lines().next().and_then(|line| {
            line.items().find_map(|item| match item {
                PositionedLayoutItem::GlyphRun(run) => {
                    let m = run.run().font_metrics();
                    Some((m.ascent, m.descent.abs()))
                }
                PositionedLayoutItem::InlineBox(_) => None,
            })
        });
        metrics.unwrap_or((px as f32 * 0.8, px as f32 * 0.2))
    }

    fn glyph(&mut self, family: &str, weight: f32, px: u32, spread: u32, colour: bool, text: &str) -> Result<Glyph, (u16, String)> {
        let layout = self.layout(family, weight, px, text);
        let advance = layout.full_width();
        let mut none = Glyph { pixels: Vec::new(), w: 0, h: 0, x: 0, y: 0, left: 0, top: 0, advance };
        // Room around the line for ink that reaches past the pen.
        let pad = px + 2;
        let width = (advance.ceil() as u32).saturating_add(2 * pad);
        let height = 3 * px + 2 * pad;
        if width > 2 * MAX_SIDE || height > 2 * MAX_SIDE {
            return Err((9, format!("a text of {width} pixels")));
        }
        let (mut context, mut pixmap) = self.canvas.take().filter(|(c, _)| u32::from(c.width()) >= width && u32::from(c.height()) >= height).unwrap_or_else(|| {
            let (w, h) = (width as u16, height as u16);
            (RenderContext::new(w, h), Pixmap::new(w, h))
        });
        context.reset();
        context.set_paint(vello_cpu::color::palette::css::WHITE);
        let (ox, oy) = (pad as f32, (pad + 2 * px) as f32);
        for line in layout.lines() {
            let baseline = line.metrics().baseline;
            for item in line.items() {
                let PositionedLayoutItem::GlyphRun(run) = item else { continue };
                let font = run.run().font().clone();
                let glyphs = run.positioned_glyphs().map(|g| vello_cpu::Glyph { id: g.id, x: ox + g.x, y: oy + g.y - baseline });
                let coords: Vec<i16> = run.run().normalized_coords().iter().map(|c| c.to_bits()).collect();
                // A font that vello_cpu cannot draw leaves no ink.
                let _ = context.glyph_run(&mut self.resources, &font).font_size(run.run().font_size()).hint(false).normalized_coords(&coords).fill_glyphs(glyphs);
            }
        }
        context.flush();
        pixmap.data_mut().fill(vello_cpu::peniko::color::PremulRgba8 { r: 0, g: 0, b: 0, a: 0 });
        context.render(&mut pixmap, &mut self.resources);
        let stride = usize::from(pixmap.width());
        let data = pixmap.data();
        let (mut x0, mut x1, mut y0, mut y1) = (usize::MAX, 0, usize::MAX, 0);
        for (i, p) in data.iter().enumerate() {
            if p.a != 0 {
                let (x, y) = (i % stride, i / stride);
                (x0, x1, y0, y1) = (x0.min(x), x1.max(x), y0.min(y), y1.max(y));
            }
        }
        if x0 != usize::MAX {
            let spread = spread as usize;
            let (w, h) = (x1 - x0 + 1 + 2 * spread, y1 - y0 + 1 + 2 * spread);
            if w > MAX_SIDE as usize || h > MAX_SIDE as usize {
                return Err((9, format!("a glyph of {w}x{h} pixels")));
            }
            // The box with its spread; what is outside the canvas has no ink.
            let at = |x: usize, y: usize| -> [u8; 4] {
                let (sx, sy) = ((x0 + x).wrapping_sub(spread), (y0 + y).wrapping_sub(spread));
                match data.get(sy.wrapping_mul(stride).wrapping_add(sx)).filter(|_| sx < stride) {
                    Some(p) if p.a != 0 => {
                        let straight = |c: u8| ((u32::from(c) * 255 + u32::from(p.a) / 2) / u32::from(p.a)).min(255) as u8;
                        [straight(p.r), straight(p.g), straight(p.b), p.a]
                    }
                    _ => [0; 4],
                }
            };
            let rgba: Vec<[u8; 4]> = (0..h).flat_map(|y| (0..w).map(move |x| (x, y))).map(|(x, y)| at(x, y)).collect();
            none.pixels = if colour {
                rgba.concat()
            } else {
                let alpha: Vec<u8> = rgba.iter().map(|p| p[3]).collect();
                field(&alpha, w, h, spread.max(1) as f64)
            };
            (none.w, none.h) = (w as u32, h as u32);
            (none.left, none.top) = (x0 as i32 - ox as i32 - spread as i32, oy as i32 - y0 as i32 + spread as i32);
        }
        self.canvas = Some((context, pixmap));
        Ok(none)
    }

    fn sheet(&mut self, family: &str, weight: f32, px: u32, spread: u32, colour: bool, texts: &[String]) -> Result<Done, (u16, String)> {
        let (ascent, descent) = self.metrics(family, weight, px);
        let mut glyphs = Vec::with_capacity(texts.len());
        let mut area = 0u64;
        for t in texts {
            let g = self.glyph(family, weight, px, spread, colour, t)?;
            area += u64::from(g.w) * u64::from(g.h);
            if area > MAX_PIXELS {
                return Err((9, "a sheet of more than 2^24 pixels".into()));
            }
            glyphs.push(g);
        }
        let (width, height) = pack(&mut glyphs);
        if width > MAX_SIDE || height > MAX_SIDE || u64::from(width) * u64::from(height) > MAX_PIXELS {
            return Err((9, format!("a sheet of {width}x{height} pixels")));
        }
        let bytes = if colour { 4 } else { 1 };
        let mut pixels = vec![0u8; bytes * width as usize * height as usize];
        for g in glyphs.iter().filter(|g| g.w > 0) {
            let row = bytes * g.w as usize;
            for y in 0..g.h as usize {
                let at = bytes * (width as usize * (g.y as usize + y) + g.x as usize);
                pixels[at..at + row].copy_from_slice(&g.pixels[row * y..row * (y + 1)]);
            }
        }
        let mut sheet = Vec::with_capacity(20 + 28 * glyphs.len());
        let mut word = |w: u32| sheet.extend_from_slice(&w.to_le_bytes());
        word(width);
        word(height);
        word(ascent.to_bits());
        word(descent.to_bits());
        word(glyphs.len() as u32);
        for g in &glyphs {
            [g.x, g.y, g.w, g.h].into_iter().for_each(&mut word);
            [(g.left as f32).to_bits(), (g.top as f32).to_bits(), g.advance.to_bits()].into_iter().for_each(&mut word);
        }
        Ok(Done::Sheet { sheet, pixels })
    }
}

/// Give each glyph with a box its place in rows, the highest first, with 1 pixel between two
/// boxes. The result is the size of the sheet, at least 1x1.
fn pack(glyphs: &mut [Glyph]) -> (u32, u32) {
    let mut order: Vec<usize> = (0..glyphs.len()).filter(|&i| glyphs[i].w > 0).collect();
    order.sort_by_key(|&i| std::cmp::Reverse(glyphs[i].h));
    let area: u64 = order.iter().map(|&i| u64::from(glyphs[i].w + 1) * u64::from(glyphs[i].h + 1)).sum();
    let limit = order.iter().map(|&i| glyphs[i].w).fold((area as f64).sqrt().ceil() as u32, u32::max);
    let (mut x, mut y, mut row, mut width, mut height) = (0, 0, 0, 1, 1);
    for i in order {
        let g = &mut glyphs[i];
        if x + g.w > limit {
            (x, y, row) = (0, y + row + 1, 0);
        }
        (g.x, g.y) = (x, y);
        x += g.w + 1;
        row = row.max(g.h);
        width = width.max(g.x + g.w);
        height = height.max(g.y + g.h);
    }
    (width, height)
}

/// The distance field of an alpha picture: 128 on the outline, more inside, 0 and 255 at `spread`
/// pixels from it. A pixel that the outline crosses has it at the place that its alpha gives. The
/// distances are those of Felzenszwalb and Huttenlocher.
fn field(alpha: &[u8], width: usize, height: usize, spread: f64) -> Vec<u8> {
    let near = |a: u8, side: f64| {
        let a = f64::from(a) / 255.0;
        if side > 0.0 {
            if a == 1.0 { 0.0 } else if a == 0.0 { FAR } else { (0.5 - a).max(0.0).powi(2) }
        } else if a == 0.0 {
            0.0
        } else if a == 1.0 {
            FAR
        } else {
            (a - 0.5).max(0.0).powi(2)
        }
    };
    let mut outside: Vec<f64> = alpha.iter().map(|&a| near(a, 1.0)).collect();
    let mut inside: Vec<f64> = alpha.iter().map(|&a| near(a, -1.0)).collect();
    distances(&mut outside, width, height);
    distances(&mut inside, width, height);
    outside.iter().zip(&inside).map(|(o, i)| (128.0 - 127.0 * (o.sqrt() - i.sqrt()) / spread).round().clamp(0.0, 255.0) as u8).collect()
}

/// Replace each value of `grid` with the least `grid[q] + (distance to q)^2`, first along the
/// columns and then along the rows.
fn distances(grid: &mut [f64], width: usize, height: usize) {
    let n = width.max(height);
    let mut line = vec![0.0; n];
    // The parabolas of the lower hull, and where each starts.
    let mut hull = vec![0usize; n];
    let mut starts = vec![0.0; n + 1];
    let mut pass = |first: usize, stride: usize, count: usize| {
        for i in 0..count {
            line[i] = grid[first + i * stride];
        }
        let mut k = 0isize;
        hull[0] = 0;
        starts[0] = -FAR;
        starts[1] = FAR;
        for q in 1..count {
            let mut s;
            loop {
                let p = hull[k as usize];
                let (qf, pf) = (q as f64, p as f64);
                s = (line[q] + qf * qf - line[p] - pf * pf) / (2.0 * qf - 2.0 * pf);
                if s > starts[k as usize] {
                    break;
                }
                k -= 1;
                if k < 0 {
                    break;
                }
            }
            k += 1;
            hull[k as usize] = q;
            starts[k as usize] = s;
            starts[k as usize + 1] = FAR;
        }
        let mut j = 0;
        for q in 0..count {
            while starts[j + 1] < q as f64 {
                j += 1;
            }
            let d = q as f64 - hull[j] as f64;
            grid[first + q * stride] = d * d + line[hull[j]];
        }
    };
    for x in 0..width {
        pass(x, width, height);
    }
    for y in 0..height {
        pass(y * width, 1, width);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_field_is_128_on_the_outline_and_falls_over_the_spread() {
        // A column of ink, one texel wide, in the middle of 9.
        let mut alpha = vec![0u8; 9];
        alpha[4] = 255;
        assert_eq!(field(&alpha, 9, 1, 4.0), [1, 33, 65, 96, 160, 96, 65, 33, 1]);
    }

    #[test]
    fn glyphs_are_packed_without_overlap_and_the_highest_first() {
        let glyph = |w, h| Glyph { pixels: Vec::new(), w, h, x: 0, y: 0, left: 0, top: 0, advance: 0.0 };
        let mut g = [glyph(4, 2), glyph(0, 0), glyph(3, 5), glyph(5, 1)];
        let (w, h) = pack(&mut g);
        assert_eq!((g[2].x, g[2].y), (0, 0));
        for (i, a) in g.iter().enumerate().filter(|(_, a)| a.w > 0) {
            assert!(a.x + a.w <= w && a.y + a.h <= h);
            for b in g[i + 1..].iter().filter(|b| b.w > 0) {
                assert!(a.x + a.w < b.x || b.x + b.w < a.x || a.y + a.h < b.y || b.y + b.h < a.y);
            }
        }
    }

    #[test]
    fn the_bundled_font_draws_a_sheet() {
        let mut r = Raster { fonts: crate::fonts::context(crate::fonts::Fonts::Bundled), layouts: LayoutContext::new(), canvas: None, resources: Resources::new() };
        let texts = ["A".to_string(), " ".to_string()];
        let Ok(Done::Sheet { sheet, pixels }) = r.sheet("sans-serif", 400.0, 48, 4, false, &texts) else { panic!("no sheet") };
        let word = |i: usize| u32::from_le_bytes(sheet[4 * i..4 * i + 4].try_into().unwrap());
        assert_eq!(word(4), 2);
        let (w, h) = (word(7), word(8));
        assert!((20..60).contains(&w) && (30..60).contains(&h), "{w}x{h}");
        assert_eq!(pixels.len(), (word(0) * word(1)) as usize);
        // The space has no box and keeps its advance.
        assert_eq!((word(5 + 7 + 2), word(5 + 7 + 3)), (0, 0));
        assert!(f32::from_bits(word(5 + 7 + 6)) > 5.0);
        assert!(pixels.iter().any(|&p| p > 140) && pixels.iter().any(|&p| p < 20));
    }
}
