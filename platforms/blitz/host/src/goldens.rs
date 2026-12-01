//! Rect and pixel goldens of the headless harness (milestone M3, docs/gpu/blitz-design.md
//! 9.1). Both are files next to the test script; `BOINK_BLESS=1` writes them instead of
//! comparing (`scripts/blitz.sh bless`).
//!
//! - **Rects**: a line per element under `<body>` in document order, indented by depth:
//!   `tag#id.class.class x,y wxh "text"` with the element's border box from Blitz's layout
//!   (`get_client_bounding_rect`, client px, one decimal), at most two classes, and the
//!   element's own text (its direct text children, at most 24 characters). Elements with no
//!   box (`display: none`) say `none`; `<style>`, `<script>`, `<link>` are left out.
//! - **Pixels**: the document painted by `vello_cpu` as a PNG; a pixel differs when a
//!   channel differs by more than TOL (default 32), and the image matches while at most
//!   PERMILLE per mille of its pixels differ (default 5): vello_cpu's SIMD paths differ
//!   slightly between CPUs. On a mismatch the actual image goes to `BOINK_ACTUAL_DIR`
//!   (default `.tmp/blitz/actual/`).

use crate::blitzview::BlitzView;
use blitz_dom::{NodeData, NodeId};

const SKIP: [&str; 6] = ["style", "script", "link", "meta", "title", "template"];

/// The rect dump of `<body>`'s elements.
pub fn rects(b: &mut BlitzView) -> String {
    b.resolve();
    let mut out = String::new();
    let kids = b.get(b.body).children.clone();
    for c in kids {
        walk(b, c, 0, &mut out);
    }
    out
}

fn num(v: f64) -> String {
    let s = format!("{v:.1}");
    s.strip_suffix(".0").map(str::to_string).unwrap_or(s)
}

fn walk(b: &BlitzView, n: NodeId, depth: usize, out: &mut String) {
    let node = b.get(n);
    let NodeData::Element(el) = &node.data else { return };
    let tag = el.name.local.to_string();
    if SKIP.contains(&tag.as_str()) {
        return;
    }
    let mut line = format!("{}{}", "  ".repeat(depth), tag);
    if let Some(id) = b.attr(n, "id") {
        line.push_str(&format!("#{id}"));
    }
    if let Some(cl) = b.attr(n, "class") {
        for c in cl.split_whitespace().take(2) {
            line.push_str(&format!(".{c}"));
        }
    }
    let has_box = node.final_layout().size.width > 0.0 || node.final_layout().size.height > 0.0 || node.primary_styles().is_some_and(|s| !s.get_box().display.is_none());
    match b.doc.get_client_bounding_rect(n).filter(|_| has_box) {
        Some(r) => line.push_str(&format!(" {},{} {}x{}", num(r.x), num(r.y), num(r.width), num(r.height))),
        None => line.push_str(" none"),
    }
    let text: String = node.children.iter().filter_map(|&c| b.get(c).text_data().map(|t| t.content.clone())).collect::<String>();
    let text = text.split_whitespace().collect::<Vec<_>>().join(" ");
    if !text.is_empty() {
        let short: String = text.chars().take(24).collect();
        line.push_str(&format!(" {short:?}"));
    }
    out.push_str(&line);
    out.push('\n');
    // A void element's children are Blitz's (the label of `input type=submit`), not ours.
    if crate::fragment::is_void(crate::blitzview::ns_of(&el.name), &tag) {
        return;
    }
    for &c in node.children.iter() {
        walk(b, c, depth + 1, out);
    }
}

/// Compare `got` with the golden at `path` (or write it when blessing). Err: the message.
pub fn check_text(path: &std::path::Path, got: &str, bless: bool) -> Result<String, String> {
    if bless {
        write(path, got.as_bytes())?;
        return Ok(format!("wrote {}", path.display()));
    }
    let want = std::fs::read_to_string(path).map_err(|e| format!("{}: {e} (BOINK_BLESS=1 writes it)", path.display()))?;
    if want == got {
        return Ok(String::new());
    }
    let (wl, gl): (Vec<&str>, Vec<&str>) = (want.lines().collect(), got.lines().collect());
    let mut msg = format!("{} differs (BOINK_BLESS=1 rewrites it):", path.display());
    let mut shown = 0;
    for i in 0..wl.len().max(gl.len()) {
        let (w, g) = (wl.get(i).copied(), gl.get(i).copied());
        if w != g {
            msg.push_str(&format!("\n    line {}: expected {:?}\n    {}     got {:?}", i + 1, w.unwrap_or("<end>"), " ".repeat((i + 1).to_string().len()), g.unwrap_or("<end>")));
            shown += 1;
            if shown == 6 {
                msg.push_str("\n    ...");
                break;
            }
        }
    }
    Err(msg)
}

fn write(path: &std::path::Path, bytes: &[u8]) -> Result<(), String> {
    if let Some(d) = path.parent() {
        let _ = std::fs::create_dir_all(d);
    }
    std::fs::write(path, bytes).map_err(|e| format!("{}: {e}", path.display()))
}

fn read_png(path: &std::path::Path) -> Result<(Vec<u8>, u32, u32), String> {
    let f = std::fs::File::open(path).map_err(|e| format!("{}: {e} (BOINK_BLESS=1 writes it)", path.display()))?;
    let mut dec = png::Decoder::new(std::io::BufReader::new(f));
    dec.set_transformations(png::Transformations::EXPAND);
    let mut r = dec.read_info().map_err(|e| format!("{}: {e}", path.display()))?;
    let mut buf = vec![0; r.output_buffer_size().unwrap_or(0)];
    let info = r.next_frame(&mut buf).map_err(|e| format!("{}: {e}", path.display()))?;
    if info.color_type != png::ColorType::Rgba || info.bit_depth != png::BitDepth::Eight {
        return Err(format!("{}: not an 8-bit RGBA PNG", path.display()));
    }
    buf.truncate(info.buffer_size());
    Ok((buf, info.width, info.height))
}

/// Compare a painted RGBA image with the PNG golden at `path` (or write it when blessing).
pub fn check_pixels(path: &std::path::Path, buf: &[u8], w: u32, h: u32, tol: u8, permille: u32, bless: bool) -> Result<String, String> {
    let ps = path.to_string_lossy().to_string();
    if bless {
        crate::ui::write_png(&ps, buf, w, h)?;
        return Ok(format!("wrote {ps} ({w}x{h})"));
    }
    let (want, ww, wh) = read_png(path)?;
    let actual = || {
        let dir = std::env::var("BOINK_ACTUAL_DIR").unwrap_or_else(|_| ".tmp/blitz/actual".into());
        let name = path.file_name().map(|n| n.to_string_lossy().to_string()).unwrap_or_else(|| "actual.png".into());
        let p = format!("{dir}/{name}");
        match crate::ui::write_png(&p, buf, w, h) {
            Ok(()) => format!(" (actual image: {p})"),
            Err(e) => format!(" (the actual image could not be written: {e})"),
        }
    };
    if (ww, wh) != (w, h) {
        return Err(format!("{ps}: the image is {w}x{h}, the golden {ww}x{wh}{}", actual()));
    }
    let mut diff = 0u64;
    let mut worst = 0u8;
    for (a, b) in buf.chunks_exact(4).zip(want.chunks_exact(4)) {
        let d = a.iter().zip(b).map(|(x, y)| x.abs_diff(*y)).max().unwrap_or(0);
        worst = worst.max(d);
        if d > tol {
            diff += 1;
        }
    }
    let total = (w as u64) * (h as u64);
    if diff * 1000 > total * permille as u64 {
        return Err(format!("{ps}: {diff} of {total} pixels differ by more than {tol} (at most {permille} per mille may; the largest difference is {worst}){}", actual()));
    }
    Ok(String::new())
}
