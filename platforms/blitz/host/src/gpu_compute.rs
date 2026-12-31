//! The GPU kinds 120 to 138 on Blitz (docs/design/gpu-worker-design.md 6.5 to 6.8, milestone
//! M1): the port of platforms/web/www/gpu.js and hostlib/gpu/gpu.zig on `wgpu`. The wire forms,
//! the statuses, the handle table, the owners and the pipeline cache key (the whole kind 121
//! `body` and the source) are theirs.
//!
//! | Rule | How |
//! | --- | --- |
//! | Render | kinds 132, 134 and 135 are `render.rs`; kind 133 is the `Target` surface here (kind 128) |
//! | Command lists | kinds 136 to 138 and the frame loop of `main.game` are `game.rs`, on this handle table |
//! | Main stack | every wgpu call runs in `on_main` (`sched::call_on_main`), never on a fiber; a free from a fiber (kind 127, a scope's end) only moves the object to `dead`, dropped on the main stack |
//! | Device (design 6.7, rule D1) | one per app: in a window app the device of the first window that has one (Vello's shared device; with `BOINK_SHARED_GPU=0` the first window's); with no window (the spec host, `--boink-run`, screenshots) a device of this module's own; no adapter: 6, `NoGpu` |
//! | Surface on another device | `BOINK_SHARED_GPU=0` only: a canvas in a window with its own device answers 3 (no copy between devices) |
//! | Limits | the adapter's `max_buffer_size` and `max_storage_buffer_binding_size`, as gpu.js and gpu.zig ask (patches/anyrender 0005 for the windows' device) |
//! | Errors | each call in a validation, internal and out-of-memory error scope: 9 or 8 with wgpu's text, never wgpu's panic |
//! | Waits | a dispatch and a read wait for the GPU on the poll thread (`boink-gpu-poll`), which pushes a completion (`completion.rs`); a cancellation point |
//! | Surfaces | `<canvas data-gpu=NAME>` (`gpu_surface.rs`): the widget paints the texture of NAME, scaled to its box; the size is the box in device pixels, as blitz-paint gives it to the widget |
//! | Resize | paint (a window) or the end of a turn (no window) sees a new size and wakes `resized!` with a completion; the new texture is made by kind 129, on the main stack of the turn: no Roc and no new texture in paint |
//! | Frame | a window: a redraw of the canvas's window, the answer after the canvas painted; no window: one frame of 16 ms |
//! | Gone | a surface whose element left the document is freed at the end of the turn, with what it owns |
//! | Cache | the bind groups and texture views of command lists are kept (`bindcache.rs`); a free, a new surface texture and a lost device drop them |
//! | Frame lists | release builds push no error scope around them (P7): the uncaptured-error callback collects their errors (`captured`), and a list with one before its submit is not submitted; task lists and debug builds keep the scopes |

use crate::completion::{Completion, Queue, Waiter};
use crate::store::mutant;
use std::cell::RefCell;
use std::collections::HashMap;
use std::sync::{Arc, Mutex, mpsc};
use blitz_dom::NodeId;
use wgpu_context::DeviceHandle;

#[path = "bindcache.rs"]
pub(crate) mod bindcache;

/// The cache of the command lists' bind groups and views.
pub(crate) type BindCache = bindcache::Cache<wgpu::BindGroup, wgpu::TextureView>;

/// An answer of a GPU kind.
pub struct Reply {
    pub status: u16,
    pub num: u64,
    pub text: Vec<u8>,
    pub body: Vec<u8>,
}

pub(crate) fn done(num: u64, text: impl Into<Vec<u8>>) -> Reply {
    Reply { status: 200, num, text: text.into(), body: Vec::new() }
}

pub(crate) fn fail(status: u16, text: impl Into<String>) -> Reply {
    Reply { status, num: 0, text: text.into().into_bytes(), body: Vec::new() }
}

fn stale(id: u64) -> Reply {
    fail(9, format!("stale or wrong handle {id}"))
}

pub(crate) fn canceled() -> Reply {
    fail(2, "")
}

/// One frame of the display with no window, ms.
const FRAME_MS: u64 = 16;

/// The texture usages of a surface (design 6.6), so that stage 2's `Target` mode reuses it.
const SURFACE_USAGES: wgpu::TextureUsages = wgpu::TextureUsages::STORAGE_BINDING
    .union(wgpu::TextureUsages::RENDER_ATTACHMENT)
    .union(wgpu::TextureUsages::TEXTURE_BINDING)
    .union(wgpu::TextureUsages::COPY_SRC)
    .union(wgpu::TextureUsages::COPY_DST);

#[derive(Clone, Copy, PartialEq)]
pub(crate) enum Owner {
    Task,
    App,
    Surface(u64),
}

pub(crate) struct Surf {
    name: String,
    pub(crate) win: usize,
    node: NodeId,
    pub(crate) tex: wgpu::Texture,
    w: u32,
    h: u32,
    /// A new texture (kind 128, a resize) makes a new number; the widget registers it again.
    pub(crate) version: u64,
    /// The size paint saw last, when it differs from the texture's.
    seen: Option<(u32, u32)>,
    owned: Vec<u64>,
    /// `Target` mode (kind 133): render passes draw into the texture; no kernel binds it.
    pub(crate) target: bool,
    resize: Vec<(Waiter, Queue)>,
    frames: Vec<(Waiter, Queue)>,
}

/// A `follow!` texture: `scale` times the size of the surface `surface`, as `spec` says.
pub(crate) struct Follow {
    surface: u64,
    scale: f32,
    spec: TextureSpec,
}

pub(crate) enum Obj {
    Buffer { buf: wgpu::Buffer, len: u64 },
    /// `version`: 0, then a new number for each new texture of a `follow!` (the generation of its
    /// cached views). `follow`: what `follow!` made it from.
    Texture { tex: wgpu::Texture, dim: wgpu::TextureViewDimension, version: u32, follow: Option<Box<Follow>> },
    Sampler(wgpu::Sampler),
    Render { p: wgpu::RenderPipeline, layouts: Vec<wgpu::BindGroupLayout>, groups: Vec<Vec<crate::render::Slot>>, key: String },
    Group { group: wgpu::BindGroup, dynamic: usize, parts: Box<crate::render::Parts> },
    Pipeline { p: wgpu::ComputePipeline, key: String, wg: u32, binds: Vec<(u32, String, u64)> },
    Surface(Box<Surf>),
    /// A read's mapping buffer, dropped on the main stack.
    Staging { _buf: wgpu::Buffer },
    /// Entries that left the cache, dropped on the main stack.
    Cached { _groups: Vec<wgpu::BindGroup>, _views: Vec<wgpu::TextureView> },
}

/// A device and its instance: wgpu compares devices by their id in their instance, and with
/// `BOINK_SHARED_GPU=0` each window's instance has a device of the same id.
pub(crate) struct Dev {
    instance: wgpu::Instance,
    pub(crate) device: wgpu::Device,
    pub(crate) queue: wgpu::Queue,
    adapter: String,
    lost: Arc<Mutex<Option<String>>>,
}

pub(crate) struct Job {
    pub(crate) device: wgpu::Device,
    pub(crate) index: wgpu::SubmissionIndex,
    /// What to run after the wait, with whether it worked; None when a map callback does it.
    pub(crate) then: Option<Box<dyn FnOnce(bool) + Send>>,
}

#[derive(Default)]
pub(crate) struct Gpu {
    /// A window app (`window.rs`): the device is a window's, never one of this module's.
    windowed: bool,
    /// Each window's instance and device, once its renderer is active.
    windows: HashMap<usize, (wgpu::Instance, wgpu::Device)>,
    windows_seen: Vec<(usize, DeviceHandle)>,
    dev: Option<Result<Dev, String>>,
    pub(crate) h: HashMap<u64, (Obj, Owner)>,
    next: u64,
    /// Pipelines by the whole kind 121 body and the source.
    pub(crate) cache: HashMap<String, u64>,
    /// Surfaces by element name.
    names: HashMap<String, u64>,
    dead: Vec<Obj>,
    poll: Option<(mpsc::Sender<Job>, std::thread::JoinHandle<()>)>,
    version: u64,
    /// The bind groups and views of command lists.
    pub(crate) binds: BindCache,
    /// The ids of the surfaces in `h`.
    surfaces: Vec<u64>,
    /// The canvas found last for a name: the selector runs again when it left.
    canvases: HashMap<String, (usize, NodeId)>,
}

thread_local! {
    static G: RefCell<Gpu> = RefCell::new(Gpu { next: 1, ..Gpu::default() });
}

pub(crate) fn with<T>(f: impl FnOnce(&mut Gpu) -> T) -> T {
    G.with(|g| f(&mut g.borrow_mut()))
}

/// Run `f` on the main stack (from a task's fiber: `sched::call_on_main`).
pub(crate) fn on_main<T>(f: impl FnOnce() -> T) -> T {
    let mut f = Some(f);
    let mut out = None;
    boink_sched::sched::call_on_main(&mut || out = f.take().map(|f| f()));
    out.unwrap_or_else(|| crate::roc::fatal("gpu: the main stack did not run"))
}

/// A future of wgpu that is ready at once on native (error scopes, adapter and device requests).
fn ready<F: std::future::Future>(f: F) -> F::Output {
    let mut f = std::pin::pin!(f);
    let mut cx = std::task::Context::from_waker(std::task::Waker::noop());
    loop {
        if let std::task::Poll::Ready(v) = f.as_mut().poll(&mut cx) {
            return v;
        }
        std::thread::yield_now();
    }
}

/// Run `f` with the device's errors caught: its value, or the status and wgpu's text (8 out of
/// memory, 9 invalid).
pub(crate) fn scoped<T>(d: &wgpu::Device, f: impl FnOnce() -> T) -> Result<T, Reply> {
    let memory = d.push_error_scope(wgpu::ErrorFilter::OutOfMemory);
    let internal = d.push_error_scope(wgpu::ErrorFilter::Internal);
    let validation = d.push_error_scope(wgpu::ErrorFilter::Validation);
    let v = f();
    let validation = ready(validation.pop());
    let internal = ready(internal.pop());
    let memory = ready(memory.pop());
    if let Some(e) = memory {
        return Err(fail(8, e.to_string()));
    }
    match validation.or(internal) {
        Some(e) => Err(fail(9, e.to_string())),
        None => Ok(v),
    }
}

/// Whether frame lists run in error scopes too: in debug builds, as on the native hosts.
pub(crate) const FRAME_SCOPES: bool = cfg!(debug_assertions);

thread_local! {
    /// Some while `captured` runs on this thread: the first uncaptured error of it.
    static CAPTURE: RefCell<Option<Option<wgpu::Error>>> = const { RefCell::new(None) };
}

/// The uncaptured-error callback of the app's device. Outside `captured` it does what wgpu's own
/// handler does (the error ends the process).
pub(crate) fn on_uncaptured(e: wgpu::Error) {
    let outside = CAPTURE.with(|c| match c.borrow_mut().as_mut() {
        Some(first) => {
            first.get_or_insert(e);
            None
        }
        None => Some(e),
    });
    if let Some(e) = outside {
        panic!("wgpu error: {e}");
    }
}

/// Whether `captured` runs on this thread and has an error.
pub(crate) fn capture_hit() -> bool {
    CAPTURE.with(|c| matches!(*c.borrow(), Some(Some(_))))
}

/// Run `f` with no error scope: its value, or what the uncaptured-error callback got on this
/// thread while it ran (wgpu reports an error inside the call that failed).
pub(crate) fn captured<T>(f: impl FnOnce() -> T) -> Result<T, Reply> {
    CAPTURE.with(|c| *c.borrow_mut() = Some(None));
    let v = f();
    match CAPTURE.with(|c| c.borrow_mut().take()).flatten() {
        None => Ok(v),
        Some(e @ wgpu::Error::OutOfMemory { .. }) => Err(fail(8, e.to_string())),
        Some(e) => Err(fail(9, e.to_string())),
    }
}

/// The features a GPU device asks for, where its adapter has them: timestamps, for the GPU time
/// of a sent list (`game.rs`).
pub(crate) fn features() -> wgpu::Features {
    use wgpu::Features as F;
    let textures = F::TEXTURE_COMPRESSION_BC | F::TEXTURE_COMPRESSION_ASTC | F::TEXTURE_COMPRESSION_ETC2 | F::RG11B10UFLOAT_RENDERABLE;
    if mutant("game-no-timestamps") { textures } else { textures | F::TIMESTAMP_QUERY }
}

/// The limits a GPU device asks for: wgpu's defaults with the adapter's buffer limits (a 4K
/// kernel's states are over the default 128 MiB a binding), as gpu.js and gpu.zig ask.
pub fn limits(adapter: &wgpu::Limits) -> wgpu::Limits {
    wgpu::Limits {
        max_buffer_size: adapter.max_buffer_size,
        max_storage_buffer_binding_size: adapter.max_storage_buffer_binding_size,
        ..wgpu::Limits::default()
    }
}

fn adapter_text(a: &wgpu::AdapterInfo) -> String {
    format!("{} ({:?})", a.name, a.backend)
}

/// The device of this module, with no window: the adapter of `WGPU_ADAPTER_NAME` or the default.
fn service() -> Result<Dev, String> {
    let instance = wgpu::Instance::new(wgpu::InstanceDescriptor::new_without_display_handle_from_env());
    let adapter = ready(wgpu::util::initialize_adapter_from_env_or_default(&instance, None)).map_err(|e| format!("no GPU adapter: {e}"))?;
    let (device, queue) = ready(adapter.request_device(&wgpu::DeviceDescriptor {
        label: Some("boink gpu"),
        required_features: adapter.features() & features(),
        required_limits: limits(&adapter.limits()),
        ..Default::default()
    }))
    .map_err(|e| format!("no GPU device: {e}"))?;
    device.on_uncaptured_error(Arc::new(on_uncaptured));
    let lost = Arc::new(Mutex::new(None));
    let l = lost.clone();
    device.set_device_lost_callback(move |_, why| *l.lock().unwrap_or_else(|e| e.into_inner()) = Some(if why.is_empty() { "device lost".into() } else { why }));
    Ok(Dev { instance, device, queue, adapter: adapter_text(&adapter.get_info()), lost })
}

impl Gpu {
    pub(crate) fn add(&mut self, obj: Obj, owner: Owner) -> u64 {
        let id = self.reserve();
        self.put(id, obj, owner)
    }

    /// The number of an object that is not there yet. A surface takes it when the game asks, so the
    /// numbers do not depend on what is ready first: a tape needs that.
    fn reserve(&mut self) -> u64 {
        self.next += 1;
        self.next - 1
    }

    fn put(&mut self, id: u64, obj: Obj, owner: Owner) -> u64 {
        if let Owner::Surface(s) = owner {
            match self.h.get_mut(&s) {
                Some((Obj::Surface(sf), _)) => sf.owned.push(id),
                _ => return self.put(id, obj, Owner::App),
            }
        }
        if matches!(obj, Obj::Surface(_)) {
            self.surfaces.push(id);
        }
        self.h.insert(id, (obj, owner));
        id
    }

    /// Free `id` and what it owns: the objects go to `dead` (no wgpu call here, a fiber may
    /// call it); the waiters of a surface are woken (their kinds then answer 9).
    fn free(&mut self, id: u64) {
        let Some((obj, _)) = self.h.remove(&id) else { return };
        self.evict(id);
        match obj {
            Obj::Pipeline { ref key, .. } | Obj::Render { ref key, .. } => {
                self.cache.remove(key);
                self.dead.push(obj);
            }
            Obj::Surface(mut s) => {
                self.surfaces.retain(|x| *x != id);
                self.names.remove(&s.name);
                self.canvases.remove(&s.name);
                for (w, q) in s.resize.drain(..).chain(s.frames.drain(..)) {
                    q.push(Completion::new(w, 9, 0, Vec::new(), Vec::new()));
                }
                for o in std::mem::take(&mut s.owned) {
                    self.free(o);
                }
                self.dead.push(Obj::Surface(s));
            }
            o => self.dead.push(o),
        }
    }

    /// The cached bind groups and views of `id` go to `dead` (no wgpu call: a fiber may free).
    fn evict(&mut self, id: u64) {
        let Ok(id) = u32::try_from(id) else { return };
        let (groups, views) = self.binds.evict(id);
        if !groups.is_empty() || !views.is_empty() {
            self.dead.push(Obj::Cached { _groups: groups, _views: views });
        }
    }

    /// The surfaces in the order of their opening.
    fn surfaces(&self) -> impl Iterator<Item = (u64, &Surf)> {
        self.surfaces.iter().filter_map(|id| match self.h.get(id) {
            Some((Obj::Surface(s), _)) => Some((*id, &**s)),
            _ => None,
        })
    }

    pub(crate) fn dev(&self) -> Option<&Dev> {
        self.dev.as_ref().and_then(|d| d.as_ref().ok())
    }
}

impl Dev {
    fn is(&self, instance: &wgpu::Instance, device: &wgpu::Device) -> bool {
        self.instance == *instance && self.device == *device
    }
}

/// The owner text of the wire: "task", "app" or "surface ID".
fn owner_of(t: &str) -> Owner {
    let mut w = t.split(' ');
    match (w.next(), w.next().and_then(|n| n.parse().ok())) {
        (Some("task"), _) => Owner::Task,
        (Some("surface"), Some(s)) => Owner::Surface(s),
        _ => Owner::App,
    }
}

pub(crate) fn pad4(n: u64) -> u64 {
    n.max(4).div_ceil(4) * 4
}

/// `n` rounded up to a multiple of 4; 0 stays 0.
pub(crate) fn pad4_all(n: u64) -> u64 {
    n.next_multiple_of(4)
}

fn buffer_usage(bits: u64) -> wgpu::BufferUsages {
    use wgpu::BufferUsages as U;
    let table = [U::STORAGE, U::UNIFORM, U::VERTEX, U::INDEX, U::COPY_SRC, U::COPY_DST, U::INDIRECT];
    table.iter().enumerate().filter(|(i, _)| bits & (1 << i) != 0).fold(U::COPY_DST | U::COPY_SRC, |u, (_, f)| u | *f)
}

fn texture_usage(bits: u64) -> wgpu::TextureUsages {
    use wgpu::TextureUsages as U;
    let table = [U::TEXTURE_BINDING, U::STORAGE_BINDING, U::RENDER_ATTACHMENT, U::COPY_SRC, U::COPY_DST];
    table.iter().enumerate().filter(|(i, _)| bits & (1 << i) != 0).fold(U::empty(), |u, (_, f)| u | *f)
}

/// A texture format of kind 131 by its Roc name (6.4): the wgpu format, bytes per texel or per
/// block (0: a depth format, no initial data), the side of a block in texels, and what WebGPU core
/// gives besides Sampled and Target, as hostlib/gpu/table.zig `formats` and gpu.js `FORMATS`:
/// storage, 4 samples, mips made on the CPU (8-bit formats), sRGB colors.
#[derive(Clone, Copy)]
struct Format {
    f: wgpu::TextureFormat,
    px: u32,
    block: u32,
    storage: bool,
    ms4: bool,
    cpu_mips: bool,
    srgb: bool,
}

fn format_of(t: &str) -> Option<Format> {
    use wgpu::{AstcBlock as A, AstcChannel as C, TextureFormat as F};
    let (f, px, storage, ms4, cpu_mips, srgb) = match t {
        "R8" => (F::R8Unorm, 1, false, true, true, false),
        "Rg8" => (F::Rg8Unorm, 2, false, true, true, false),
        "Rgba8" => (F::Rgba8Unorm, 4, true, true, true, false),
        "Rgba8Srgb" => (F::Rgba8UnormSrgb, 4, false, true, true, true),
        "Bgra8" => (F::Bgra8Unorm, 4, false, true, true, false),
        "Bgra8Srgb" => (F::Bgra8UnormSrgb, 4, false, true, true, true),
        "Rg16Float" => (F::Rg16Float, 4, false, true, false, false),
        "Rgba16Float" => (F::Rgba16Float, 8, true, true, false, false),
        "R32Float" => (F::R32Float, 4, true, true, false, false),
        "Rgba32Float" => (F::Rgba32Float, 16, true, false, false, false),
        "Depth32" => (F::Depth32Float, 0, false, true, false, false),
        "Depth24Stencil8" => (F::Depth24PlusStencil8, 0, false, true, false, false),
        "Rg11b10Float" => (F::Rg11b10Ufloat, 4, false, true, false, false),
        "Bc5" => (F::Bc5RgUnorm, 16, false, false, false, false),
        "Bc7" => (F::Bc7RgbaUnorm, 16, false, false, false, false),
        "Bc7Srgb" => (F::Bc7RgbaUnormSrgb, 16, false, false, false, true),
        "Astc4x4" => (F::Astc { block: A::B4x4, channel: C::Unorm }, 16, false, false, false, false),
        "Astc4x4Srgb" => (F::Astc { block: A::B4x4, channel: C::UnormSrgb }, 16, false, false, false, true),
        "EacRg11" => (F::EacRg11Unorm, 16, false, false, false, false),
        _ => return None,
    };
    Some(Format { f, px, block: f.block_dimensions().0, storage, ms4, cpu_mips, srgb })
}

/// The names that `format_of` knows.
const FORMATS: [&str; 19] = ["R8", "Rg8", "Rgba8", "Rgba8Srgb", "Bgra8", "Bgra8Srgb", "Rg16Float", "Rgba16Float", "R32Float", "Rgba32Float", "Depth32", "Depth24Stencil8", "Rg11b10Float", "Bc5", "Bc7", "Bc7Srgb", "Astc4x4", "Astc4x4Srgb", "EacRg11"];

// ---------------------------------------------------------------- uploads in parts

/// Kind 145 of `hostlib/media` (media.rs), on the main stack: `text` is "about ID", or where the
/// bytes go: "range ID AT", "levels ID LAYER FIRST COUNT", "rect ID LAYER X Y W H MIPS [LEVEL]".
/// The answers are those of hostlib/gpu (gpu.zig `uploadInto`).
pub(crate) fn upload(text: &[u8], body: &[u8]) -> (u16, Vec<u8>) {
    let r = with(|g| uploaded(g, &String::from_utf8_lossy(text), body));
    (r.status, r.text)
}

fn uploaded(g: &mut Gpu, text: &str, body: &[u8]) -> Reply {
    let bad = || fail(9, format!("upload into {text}"));
    let mut words = text.split(' ');
    let head = words.next().unwrap_or("");
    let Ok(n) = words.map(str::parse::<u64>).collect::<Result<Vec<_>, _>>() else { return bad() };
    if g.dev().is_none() {
        return fail(6, "no GPU device");
    }
    match (head, &n[..]) {
        ("about", &[id]) => about(g, id),
        ("range", &[id, at]) => write(g, id, &at.to_string(), body),
        ("levels", &[id, layer, first, count]) => {
            let t = match upload_target(g, id, layer) {
                Ok(t) => t,
                Err(r) => return r,
            };
            let levels = t.tex.mip_level_count() as u64;
            if count == 0 || first.saturating_add(count) > levels {
                return fail(9, format!("levels {first}+{count} of a texture with {levels}"));
            }
            let want: u64 = (first..first + count).map(|i| t.level_bytes(i as u32)).sum();
            if body.len() as u64 != want {
                return fail(9, format!("{} bytes for {count} levels of {want} bytes", body.len()));
            }
            let layer = layer as u32;
            let mut at = 0;
            written(g, |g| {
                for i in first as u32..(first + count) as u32 {
                    let len = t.level_bytes(i) as usize;
                    let (w, h) = (level(t.tex.width(), i), level(t.tex.height(), i));
                    t.put(g, i, layer, [0, 0, w, h], &body[at..at + len]);
                    at += len;
                }
            })
        }
        ("rect", &[id, layer, x, y, w, h, mips, ref rest @ ..]) if rest.len() <= 1 => {
            let t = match upload_target(g, id, layer) {
                Ok(t) => t,
                Err(r) => return r,
            };
            let mips = mips == 1;
            let lv = rest.first().copied().unwrap_or(0);
            if lv >= u64::from(t.tex.mip_level_count()) || (mips && lv > 0) {
                return fail(9, format!("level {lv} of a texture with {}", t.tex.mip_level_count()));
            }
            let (lv, f) = (lv as u32, t.format);
            let (lw, lh) = (level(t.tex.width(), lv), level(t.tex.height(), lv));
            let k = u64::from(f.block);
            if x % k != 0 || y % k != 0 || w % k != 0 || h % k != 0 {
                return fail(9, format!("a part that is not in blocks of {k} texels"));
            }
            let past = |at: u64, size: u64, level: u32| at.saturating_add(size) > u64::from(level).next_multiple_of(k);
            if w == 0 || h == 0 || past(x, w, lw) || past(y, h, lh) {
                return fail(9, format!("a part {x},{y} {w}x{h} of a {lw}x{lh} texture"));
            }
            let want = (w / k) * (h / k) * u64::from(f.px);
            if body.len() as u64 != want {
                return fail(9, format!("{} bytes for a part of {want} bytes", body.len()));
            }
            let whole = w == u64::from(t.tex.width()) && h == u64::from(t.tex.height());
            let smaller = mips && t.tex.mip_level_count() > 1;
            if smaller && !(whole && f.cpu_mips) {
                return fail(3, "smaller levels only from a whole 8-bit picture on blitz");
            }
            let layer = layer as u32;
            written(g, |g| {
                t.put(g, lv, layer, [x as u32, y as u32, w as u32, h as u32], body);
                if smaller {
                    let mut prev: Vec<u8> = Vec::new();
                    for i in 1..t.tex.mip_level_count() {
                        let from = if i == 1 { body } else { &prev };
                        prev = halve(from, level(t.tex.width(), i - 1), level(t.tex.height(), i - 1), 1, false, f.px, f.srgb);
                        t.put(g, i, layer, [0, 0, level(t.tex.width(), i), level(t.tex.height(), i)], &prev);
                    }
                }
            })
        }
        _ => bad(),
    }
}

/// Run writes with the device's errors caught.
fn written(g: &mut Gpu, f: impl FnOnce(&Gpu)) -> Reply {
    let d = g.dev().map(|d| d.device.clone()).expect("open");
    match scoped(&d, || f(g)) {
        Ok(()) => done(0, ""),
        Err(r) => r,
    }
}

/// What an upload must know before its first part: "buffer LEN" or
/// "texture W H LEVELS LAYERS PX BLOCK USAGE FORMAT" (gpu.zig `aboutInto`).
fn about(g: &mut Gpu, id: u64) -> Reply {
    if let Some((Obj::Buffer { len, .. }, _)) = g.h.get(&id) {
        return done(0, format!("buffer {len}"));
    }
    let t = match upload_target(g, id, 0) {
        Ok(t) => t,
        Err(r) => return r,
    };
    let (tex, f) = (&t.tex, t.format);
    let table = [wgpu::TextureUsages::TEXTURE_BINDING, wgpu::TextureUsages::STORAGE_BINDING, wgpu::TextureUsages::RENDER_ATTACHMENT, wgpu::TextureUsages::COPY_SRC, wgpu::TextureUsages::COPY_DST];
    let usage: u32 = table.iter().enumerate().filter(|(_, u)| tex.usage().contains(**u)).map(|(i, _)| 1 << i).sum();
    done(0, format!("texture {} {} {} {} {} {} {usage} {}", tex.width(), tex.height(), tex.mip_level_count(), tex.depth_or_array_layers(), f.px, f.block, t.name))
}

struct UploadTarget {
    tex: wgpu::Texture,
    format: Format,
    name: &'static str,
}

impl UploadTarget {
    fn level_bytes(&self, i: u32) -> u64 {
        let blocks = |n: u32| u64::from(level(n, i).div_ceil(self.format.block));
        blocks(self.tex.width()) * blocks(self.tex.height()) * u64::from(self.format.px)
    }

    /// The texels `[x, y, w, h]` of a level of one layer, whole blocks.
    fn put(&self, g: &Gpu, mip: u32, layer: u32, [x, y, w, h]: [u32; 4], data: &[u8]) {
        let block = self.format.block;
        let (columns, rows) = (w.div_ceil(block), h.div_ceil(block));
        let at = wgpu::TexelCopyTextureInfo { texture: &self.tex, mip_level: mip, origin: wgpu::Origin3d { x, y, z: layer }, aspect: wgpu::TextureAspect::All };
        let layout = wgpu::TexelCopyBufferLayout { offset: 0, bytes_per_row: Some(columns * self.format.px), rows_per_image: Some(rows) };
        let size = wgpu::Extent3d { width: columns * block, height: rows * block, depth_or_array_layers: 1 };
        g.dev().expect("open").queue.write_texture(at, data, layout, size);
    }
}

/// A 2D texture that a write can go into.
fn upload_target(g: &Gpu, id: u64, layer: u64) -> Result<UploadTarget, Reply> {
    let Some((Obj::Texture { tex, .. }, _)) = g.h.get(&id) else { return Err(stale(id)) };
    let found = FORMATS.iter().find_map(|n| format_of(n).filter(|f| f.f == tex.format()).map(|f| (*n, f)));
    let writable = tex.usage().contains(wgpu::TextureUsages::COPY_DST) && tex.dimension() == wgpu::TextureDimension::D2 && tex.sample_count() == 1;
    let Some((name, format)) = found.filter(|(_, f)| writable && f.px > 0) else {
        return Err(fail(9, format!("texture {id}: a 2D color texture with CopyDst and one sample")));
    };
    if layer >= u64::from(tex.depth_or_array_layers()) {
        return Err(fail(9, format!("layer {layer} of {}", tex.depth_or_array_layers())));
    }
    Ok(UploadTarget { tex: tex.clone(), format, name })
}

/// Size `n` at level `i`: max(1, n >> i).
fn level(n: u32, i: u32) -> u32 {
    n.checked_shr(i).unwrap_or(0).max(1)
}

/// Kind 131 `text` "FORMAT\tUSAGE\tMIPS\tOWNER\tDIMENSION\tLAYERS\tDEPTH\tSAMPLES\tGENERATE".
#[derive(Clone)]
pub(crate) struct TextureSpec {
    w: u32,
    h: u32,
    format: Format,
    usage: u64,
    mips: u32,
    dim: String,
    layers: u32,
    depth: u32,
    samples: u32,
    generate: bool,
}

impl TextureSpec {
    /// A text that is not kind 131's: None (status 9). core checks the other wrong values first.
    fn parse(num: u64, text: &str) -> Option<TextureSpec> {
        let w: Vec<&str> = text.split('\t').collect();
        let count = |k: usize| w.get(k).and_then(|v| v.parse::<u32>().ok()).filter(|v| *v > 0);
        let t = TextureSpec {
            w: (num >> 32) as u32,
            h: num as u32,
            format: format_of(w.first()?)?,
            usage: w.get(1)?.parse().ok()?,
            mips: count(2)?,
            dim: w.get(4).filter(|d| ["D2", "D2Array", "Cube", "D3"].contains(d))?.to_string(),
            layers: count(5)?,
            depth: count(6)?,
            samples: count(7)?,
            generate: w.get(8) == Some(&"1"),
        };
        (t.w > 0 && t.h > 0).then_some(t)
    }

    /// The slices of level `i`: 1, the layers, 6 per cube, or the depth of the level (D3).
    fn slices(&self, i: u32) -> u32 {
        match self.dim.as_str() {
            "D2" => 1,
            "D2Array" => self.layers,
            "Cube" => 6 * self.layers,
            _ => level(self.depth, i),
        }
    }

    /// The dimension of the view that a kernel binds. WGSL has no storage cube, so a cube that a
    /// kernel writes is an array of its faces.
    fn view_dimension(&self) -> wgpu::TextureViewDimension {
        match self.dim.as_str() {
            "D2" => wgpu::TextureViewDimension::D2,
            "D2Array" => wgpu::TextureViewDimension::D2Array,
            "D3" => wgpu::TextureViewDimension::D3,
            _ if self.usage & 2 != 0 => wgpu::TextureViewDimension::D2Array,
            _ if self.layers > 1 => wgpu::TextureViewDimension::CubeArray,
            _ => wgpu::TextureViewDimension::Cube,
        }
    }

    /// The levels in the bytes: level 0 only with GENERATE.
    fn sent(&self) -> u32 {
        if self.generate { 1 } else { self.mips }
    }

    /// The blocks (texels with no blocks) of a row and the rows of level `i`.
    fn blocks(&self, i: u32) -> (u32, u32) {
        (level(self.w, i).div_ceil(self.format.block), level(self.h, i).div_ceil(self.format.block))
    }

    fn level_len(&self, i: u32) -> usize {
        let (x, y) = self.blocks(i);
        x as usize * y as usize * self.slices(i) as usize * self.format.px as usize
    }

    /// The size of level `i`, whole blocks.
    fn extent(&self, i: u32) -> wgpu::Extent3d {
        let (x, y) = self.blocks(i);
        wgpu::Extent3d { width: x * self.format.block, height: y * self.format.block, depth_or_array_layers: self.slices(i) }
    }

    /// Status 3 (6.4): what this host cannot make.
    fn unsupported(&self, body_len: usize, device: wgpu::Features) -> Option<&'static str> {
        let f = &self.format;
        // The usage bits of StorageWrite and Target.
        let (written, drawn) = (self.usage & 2 != 0, self.usage & 4 != 0);
        let renderable = f.f != wgpu::TextureFormat::Rg11b10Ufloat || device.contains(wgpu::Features::RG11B10UFLOAT_RENDERABLE);
        if !device.contains(f.f.required_features()) {
            Some("this compressed format is not on this device")
        } else if f.block > 1 && (drawn || self.dim == "D3") {
            Some("a compressed format as a render target or a volume")
        } else if !renderable && (drawn || self.samples > 1) {
            Some("Rg11b10Float as a render target is not on this device")
        } else if body_len > 0 && f.px == 0 {
            Some("a depth format takes no initial data")
        } else if written && !f.storage {
            Some("this format as a storage texture is not in WebGPU core")
        } else if self.samples > 1 && (self.samples != 4 || !f.ms4) {
            Some("this sample count of this format: WebGPU core has 1 or 4")
        } else if self.generate && !f.cpu_mips {
            Some("generate_mips of this format is not on this host")
        } else {
            None
        }
    }
}

fn to_linear(v: u8) -> f32 {
    let x = v as f32 / 255.0;
    if x <= 0.04045 { x / 12.92 } else { ((x + 0.055) / 1.055).powf(2.4) }
}

fn to_srgb(v: f32) -> f32 {
    255.0 * if v <= 0.0031308 { v * 12.92 } else { 1.055 * v.powf(1.0 / 2.4) - 0.055 }
}

/// The next mip level of 8-bit texels (as hostlib/gpu/table.zig `halve`): each texel the mean of
/// the 2 by 2 (D3: 2 by 2 by 2) texels under it, clamped at the edge; sRGB colors in linear light.
fn halve(src: &[u8], w: u32, h: u32, n: u32, volume: bool, px: u32, srgb: bool) -> Vec<u8> {
    let (w, h, n, px) = (w as usize, h as usize, n as usize, px as usize);
    let (w2, h2) = ((w / 2).max(1), (h / 2).max(1));
    let n2 = if volume { (n / 2).max(1) } else { n };
    let zs = if volume { 2 } else { 1 };
    let mut out = vec![0u8; w2 * h2 * n2 * px];
    for z in 0..n2 {
        for y in 0..h2 {
            for x in 0..w2 {
                for c in 0..px {
                    let lin = srgb && c < 3;
                    let mut sum = 0.0f32;
                    for dz in 0..zs {
                        for dy in 0..2 {
                            for dx in 0..2 {
                                let sz = if volume { (2 * z + dz).min(n - 1) } else { z };
                                let v = src[((sz * h + (2 * y + dy).min(h - 1)) * w + (2 * x + dx).min(w - 1)) * px + c];
                                sum += if lin { to_linear(v) } else { v as f32 };
                            }
                        }
                    }
                    let m = sum / (4 * zs) as f32;
                    out[((z * h2 + y) * w2 + x) * px + c] = (if lin { to_srgb(m) } else { m }).round().clamp(0.0, 255.0) as u8;
                }
            }
        }
    }
    out
}

pub(crate) fn poller(g: &mut Gpu) -> mpsc::Sender<Job> {
    let (tx, _) = g.poll
        .get_or_insert_with(|| {
            let (tx, rx) = mpsc::channel::<Job>();
            let spawned = std::thread::Builder::new().name("boink-gpu-poll".into()).spawn(move || {
                for j in rx {
                    let waited = j.device.poll(wgpu::PollType::Wait { submission_index: Some(j.index), timeout: None });
                    if let Some(then) = j.then {
                        then(waited.is_ok());
                    }
                }
            });
            match spawned {
                Ok(thread) => (tx, thread),
                Err(e) => crate::roc::fatal(&format!("gpu: cannot start the poll thread: {e}")),
            }
        });
    tx.clone()
}

// ---------------------------------------------------------------- the window side

/// A window app (`window.rs`, before its first window): kind 120 waits for a window's device.
pub fn set_windowed() {
    with(|g| g.windowed = true);
}

/// Window `k`'s renderer is active on `d` (each frame; `window.rs` `redraw`).
pub fn note_window(k: usize, d: Option<&DeviceHandle>) {
    let Some(d) = d else { return };
    with(|g| {
        if !g.windows.contains_key(&k) {
            g.windows.insert(k, (d.instance.clone(), d.device.clone()));
            g.windows_seen.push((k, d.clone()));
        }
    });
}

/// What the widget of `name` paints in a box of `w` by `h` device pixels on `device`: the
/// surface's texture, its number and size; None when no surface has the name or it is on
/// another device. A size other than the texture's wakes `resized!`; a frame waiter is
/// answered (the canvas is in this frame).
pub fn paint(name: &str, on: &DeviceHandle, w: u32, h: u32) -> Option<(wgpu::Texture, u64, u32, u32)> {
    with(|g| {
        if !g.dev()?.is(&on.instance, &on.device) {
            return None;
        }
        let id = *g.names.get(name)?;
        let Some((Obj::Surface(s), _)) = g.h.get_mut(&id) else { return None };
        if (w, h) != (s.w, s.h) && s.seen != Some((w, h)) {
            s.seen = Some((w, h));
            for (wt, q) in s.resize.drain(..) {
                q.push(Completion::new(wt, 200, 0, Vec::new(), Vec::new()));
            }
        }
        for (wt, q) in s.frames.drain(..) {
            q.push(Completion::new(wt, 200, 0, Vec::new(), Vec::new()));
        }
        Some((s.tex.clone(), s.version, s.w, s.h))
    })
}

// ---------------------------------------------------------------- the DOM

/// The `<canvas data-gpu=NAME>` of an open window: its window and node.
pub(crate) fn find(name: &str) -> Option<(usize, NodeId)> {
    // The node found before, while it is still that canvas: no selector runs.
    if let Some((k, node)) = with(|g| g.canvases.get(name).copied()) {
        if node_alive(k, node, name) {
            return Some((k, node));
        }
        with(|g| g.canvases.remove(name));
    }
    let found = select(name)?;
    with(|g| g.canvases.insert(name.to_string(), found));
    Some(found)
}

fn select(name: &str) -> Option<(usize, NodeId)> {
    let b = crate::ui::all();
    for k in b.open() {
        let Some(v) = crate::ui::win(k) else { continue };
        let Ok(ns) = v.doc.query_selector_all("canvas[data-gpu]") else { continue };
        if let Some(n) = ns.iter().find(|&&n| v.base().get_node(n).and_then(|x| x.attr(blitz_dom::LocalName::from("data-gpu"))) == Some(name)) {
            return Some((k, *n));
        }
    }
    None
}

/// The size of the canvas of `name` in device pixels; None with no such canvas laid out.
pub(crate) fn canvas_size(name: &str) -> Option<(u32, u32)> {
    let (k, node) = find(name)?;
    size_of(k, node, name)
}

/// The size of the canvas in device pixels, as blitz-paint gives it to the widget; None when
/// it is not laid out or left the document.
fn size_of(k: usize, node: NodeId, name: &str) -> Option<(u32, u32)> {
    let v = crate::ui::win(k)?;
    let d = v.base();
    let n = d.get_node(node)?;
    if !n.flags.is_in_document() || n.attr(blitz_dom::LocalName::from("data-gpu")) != Some(name) {
        return None;
    }
    let scale = d.viewport().scale_f64();
    let l = n.final_layout().size;
    let (w, h) = ((l.width as f64 * scale) as u32, (l.height as f64 * scale) as u32);
    (w > 0 && h > 0).then_some((w, h))
}

/// The end of a task turn, on the main stack: drop the freed objects; free the surfaces whose
/// element left; wake `resized!` when the box has another size (no window: nothing paints).
pub fn end_turn() {
    let dead = with(|g| std::mem::take(&mut g.dead));
    drop(dead);
    let surfaces: Vec<(u64, usize, NodeId, String, (u32, u32), bool)> = with(|g| g.surfaces().map(|(id, s)| (id, s.win, s.node, s.name.clone(), (s.w, s.h), !s.resize.is_empty())).collect());
    for (id, k, node, name, size, waits) in surfaces {
        match size_of(k, node, &name) {
            None if !node_alive(k, node, &name) => with(|g| g.free(id)),
            Some(now) if waits && now != size => with(|g| {
                if let Some((Obj::Surface(s), _)) = g.h.get_mut(&id) {
                    for (w, q) in s.resize.drain(..) {
                        q.push(Completion::new(w, 200, 0, Vec::new(), Vec::new()));
                    }
                }
            }),
            _ => {}
        }
    }
    let dead = with(|g| std::mem::take(&mut g.dead));
    drop(dead);
}

/// Before a command list: a `Target` surface takes the size of its canvas, with the old picture,
/// and the `follow!` textures take their surface's.
pub(crate) fn sync_targets() {
    let targets: Vec<(u64, usize, NodeId, String)> = with(|g| g.surfaces().filter(|(_, s)| s.target).map(|(id, s)| (id, s.win, s.node, s.name.clone())).collect());
    for (id, k, node, name) in targets {
        let Some((w, h)) = size_of(k, node, &name).filter(|_| !mutant("render-target-size-kept")) else { continue };
        with(|g| {
            let Some((d, q)) = g.dev().map(|d| (d.device.clone(), d.queue.clone())) else { return };
            let version = g.version + 1;
            let Some((Obj::Surface(s), _)) = g.h.get_mut(&id) else { return };
            if (w, h) == (s.w, s.h) {
                return;
            }
            let Ok(tex) = surface_texture(&d, &q, w, h, Some((&s.tex, s.w, s.h))) else { return };
            (s.tex, s.w, s.h, s.seen, s.version) = (tex, w, h, None, version);
            for (wt, queue) in s.resize.drain(..) {
                queue.push(Completion::new(wt, 200, 0, Vec::new(), Vec::new()));
            }
            g.version = version;
            g.evict(id);
        });
    }
    sync_follows();
}

/// The canvas is still in its window's document with its name.
fn node_alive(k: usize, node: NodeId, name: &str) -> bool {
    crate::ui::win(k)
        .and_then(|v| v.base().get_node(node).map(|n| n.flags.is_in_document() && n.element_data().is_some_and(|e| &*e.name.local == "canvas") && n.attr(blitz_dom::LocalName::from("data-gpu")) == Some(name)))
        .unwrap_or(false)
}

/// Spec host only (`host gpu-task`): the handles whose owner is a task.
#[cfg(feature = "spec")]
pub fn task_handles() -> usize {
    with(|g| g.h.values().filter(|(_, o)| *o == Owner::Task).count())
}

/// Spec host only (`host surface`): the size and the RGBA rows of the surface of `name`.
#[cfg(feature = "spec")]
pub fn read_surface(name: &str) -> Result<(u32, u32, Vec<u8>), String> {
    let (tex, w, h, d, q) = with(|g| {
        let Some((Obj::Surface(s), _)) = g.names.get(name).and_then(|id| g.h.get(id)) else { return Err(format!("no GPU surface of the name {name:?}")) };
        let d = g.dev().ok_or("no GPU device")?;
        Ok((s.tex.clone(), s.w, s.h, d.device.clone(), d.queue.clone()))
    })?;
    let row = (w * 4).next_multiple_of(wgpu::COPY_BYTES_PER_ROW_ALIGNMENT);
    let buf = d.create_buffer(&wgpu::BufferDescriptor { label: Some("boink spec surface"), size: u64::from(row) * u64::from(h), usage: wgpu::BufferUsages::MAP_READ | wgpu::BufferUsages::COPY_DST, mapped_at_creation: false });
    let mut e = d.create_command_encoder(&Default::default());
    let to = wgpu::TexelCopyBufferInfo { buffer: &buf, layout: wgpu::TexelCopyBufferLayout { offset: 0, bytes_per_row: Some(row), rows_per_image: None } };
    e.copy_texture_to_buffer(tex.as_image_copy(), to, wgpu::Extent3d { width: w, height: h, depth_or_array_layers: 1 });
    let index = q.submit([e.finish()]);
    buf.map_async(wgpu::MapMode::Read, .., |_| {});
    d.poll(wgpu::PollType::Wait { submission_index: Some(index), timeout: None }).map_err(|e| e.to_string())?;
    let data = buf.get_mapped_range(..).map_err(|e| e.to_string())?;
    let rgba = data.chunks(row as usize).flat_map(|r| r[..w as usize * 4].iter().copied()).collect();
    Ok((w, h, rgba))
}

/// A mapping buffer that is not needed any more: dropped on the main stack, from any stack.
pub(crate) fn bury(buf: wgpu::Buffer) {
    with(|g| g.dead.push(Obj::Staging { _buf: buf }));
}

/// The bit of a `TaskIo::own` id that stands for the sent lists of a scope (`game::end_scope`).
pub(crate) const SENT: u64 = 1 << 57;

/// A handle that a task's scope ends with (`tasks.rs`, owner `Task`): freed, from any stack.
pub fn release(id: u64) {
    with(|g| g.free(id));
}

/// The end of the run: every handle goes, on the main stack. The poll thread ends first: a
/// sent list that nobody waited for is still on it, and the device must not drop there while
/// the process exits.
pub fn shutdown() {
    if let Some((tx, thread)) = with(|g| g.poll.take()) {
        drop(tx);
        let _ = thread.join();
    }
    let all = with(|g| {
        g.binds.clear();
        g.surfaces.clear();
        g.canvases.clear();
        g.names.clear();
        g.cache.clear();
        let mut out: Vec<Obj> = g.h.drain().map(|(_, (o, _))| o).collect();
        out.append(&mut g.dead);
        out
    });
    drop(all);
}

// ---------------------------------------------------------------- the kinds

/// What a task's GPU kind needs of the task layer (`tasks.rs`).
pub trait TaskIo {
    /// Sleep `ms` on the task layer's clock; false when canceled.
    fn sleep(&mut self, ms: u64) -> bool;
    /// Start an operation that ends with one completion and wait for it; None when canceled.
    fn wait(&mut self, start: &mut dyn FnMut(Waiter, Queue)) -> Option<Completion>;
    /// The handle belongs to the innermost scope of the running task.
    fn own(&mut self, id: u64);
    /// The running task and its innermost scope.
    fn scope(&mut self) -> (u64, u64);
    fn canceled(&self) -> bool;
}

/// Kind `kind` (120 to 138) from a task.
pub fn call(kind: u32, num: u64, text: &str, body: &[u8], io: &mut dyn TaskIo) -> Reply {
    if !matches!(kind, 120..=138) {
        return fail(3, format!("not in this stage of the GPU kinds: kind {kind}"));
    }
    if kind == 127 {
        with(|g| g.free(num));
        return done(0, "");
    }
    // The device: kind 120 waits for a window's; every other kind needs it open.
    loop {
        match on_main(|| with(open)) {
            Open::Ready => break,
            Open::Wait => {
                if !io.sleep(FRAME_MS) {
                    return canceled();
                }
            }
            Open::Answer(r) => return r,
        }
    }
    match kind {
        120 => on_main(|| with(|g| g.dev().map_or_else(|| fail(6, "no GPU"), |d| done(1, d.adapter.clone())))),
        121 => on_main(|| with(|g| pipeline(g, num, text, body))),
        122 | 123 => {
            let r = on_main(|| with(|g| buffer(g, kind, num, text, body)));
            own(r, text, kind, io)
        }
        124 => on_main(|| with(|g| write(g, num, text, body))),
        125 => dispatch(num, text, io),
        126 => read(num, text, io),
        128 => surface(text, false, io),
        132 => on_main(|| with(|g| crate::render::sampler(g, text))),
        133 => surface(text.split('\t').next().unwrap_or(""), true, io),
        134 => on_main(|| with(|g| crate::render::pipelines(g, num, body))),
        135 => on_main(|| with(|g| crate::render::group(g, num, text, body))),
        129 => resized(num, text, io),
        130 => frame(num, io),
        131 => {
            let r = on_main(|| with(|g| texture(g, num, text, body)));
            own(r, text.split('\t').nth(3).unwrap_or(""), 131, io)
        }
        136..=138 => crate::game::task(kind, num, body, io),
        _ => fail(3, format!("not on this host: GPU kind {kind}")),
    }
}

/// The kinds that make and free a handle, for tests: a test has no scheduler, so no main stack
/// to call.
#[cfg(test)]
pub(crate) fn test_kind(kind: u32, num: u64, text: &str, body: &[u8]) -> Reply {
    with(|g| match kind {
        121 => pipeline(g, num, text, body),
        123 => buffer(g, kind, num, text, body),
        127 => {
            g.free(num);
            done(0, "")
        }
        131 => texture(g, num, text, body),
        _ => fail(3, "not a test kind"),
    })
}

/// A new handle of owner `Task` goes to the running task's scope.
fn own(r: Reply, text: &str, kind: u32, io: &mut dyn TaskIo) -> Reply {
    let o = if kind == 123 { text.split('\t').nth(1).unwrap_or("") } else { text };
    if r.status == 200 && owner_of(o) == Owner::Task {
        io.own(r.num);
    }
    r
}

pub(crate) enum Open {
    Ready,
    Wait,
    Answer(Reply),
}

pub(crate) fn open(g: &mut Gpu) -> Open {
    std::mem::take(&mut g.dead);
    if g.dev.is_none() {
        if g.windowed {
            // The main window's device: Vello's shared one, or the main window's own with BOINK_SHARED_GPU=0.
            let Some((_, h)) = g.windows_seen.iter().find(|(k, _)| *k == 0) else { return Open::Wait };
            let adapter = adapter_text(&h.adapter.get_info());
            h.device.on_uncaptured_error(Arc::new(on_uncaptured));
            g.dev = Some(Ok(Dev { instance: h.instance.clone(), device: h.device.clone(), queue: h.queue.clone(), adapter, lost: Arc::new(Mutex::new(None)) }));
        } else {
            g.dev = Some(service());
        }
    }
    match &g.dev {
        Some(Err(why)) => Open::Answer(fail(6, why.clone())),
        Some(Ok(d)) => match d.lost.lock().unwrap_or_else(|e| e.into_inner()).clone() {
            Some(why) => {
                g.binds.clear();
                Open::Answer(fail(11, why))
            }
            None => Open::Ready,
        },
        None => Open::Wait,
    }
}

fn pipeline(g: &mut Gpu, contract: u64, source: &str, layout: &[u8]) -> Reply {
    if contract != 1 {
        return fail(9, format!("kernel contract {contract}: this host knows contract 1"));
    }
    let text = String::from_utf8_lossy(layout).into_owned();
    let key = format!("{text}\0{source}");
    if let Some(id) = g.cache.get(&key) {
        return done(*id, "");
    }
    let mut lines = text.split('\n');
    let entry = lines.next().unwrap_or("").to_string();
    let wg = lines.next().and_then(|w| w.parse().ok()).unwrap_or(1u32).max(1);
    let binds: Vec<(u32, String, u64)> = lines
        .filter(|l| !l.is_empty())
        .map(|l| {
            let w: Vec<&str> = l.split(' ').collect();
            (w.first().and_then(|s| s.parse().ok()).unwrap_or(0), w.get(1).unwrap_or(&"r").to_string(), w.get(2).and_then(|s| s.parse().ok()).unwrap_or(0))
        })
        .collect();
    let d = g.dev().map(|d| d.device.clone()).expect("open");
    let made = scoped(&d, || {
        let module = d.create_shader_module(wgpu::ShaderModuleDescriptor { label: Some("boink kernel"), source: wgpu::ShaderSource::Wgsl(source.into()) });
        d.create_compute_pipeline(&wgpu::ComputePipelineDescriptor {
            label: Some("boink kernel"),
            layout: None,
            module: &module,
            entry_point: Some(&entry),
            compilation_options: Default::default(),
            cache: None,
        })
    });
    match made {
        Ok(p) => {
            let id = g.add(Obj::Pipeline { p, key: key.clone(), wg, binds }, Owner::App);
            g.cache.insert(key, id);
            done(id, "")
        }
        Err(r) => r,
    }
}

fn buffer(g: &mut Gpu, kind: u32, num: u64, text: &str, body: &[u8]) -> Reply {
    let (size, usage, owner) = if kind == 122 {
        (body.len() as u64, num, owner_of(text))
    } else {
        let mut w = text.split('\t');
        (num, w.next().and_then(|u| u.parse().ok()).unwrap_or(0), owner_of(w.next().unwrap_or("")))
    };
    let (d, q) = g.dev().map(|d| (d.device.clone(), d.queue.clone())).expect("open");
    let made = scoped(&d, || {
        let buf = d.create_buffer(&wgpu::BufferDescriptor { label: Some("boink buffer"), size: pad4(size), usage: buffer_usage(usage), mapped_at_creation: false });
        if !body.is_empty() {
            let mut data = body.to_vec();
            data.resize(pad4(size) as usize, 0);
            q.write_buffer(&buf, 0, &data);
        }
        buf
    });
    match made {
        Ok(buf) => done(g.add(Obj::Buffer { buf, len: size }, owner), ""),
        Err(r) => r,
    }
}

fn write(g: &mut Gpu, id: u64, text: &str, body: &[u8]) -> Reply {
    let off: u64 = text.trim().parse().unwrap_or(u64::MAX);
    let Some((Obj::Buffer { buf, len }, _)) = g.h.get(&id) else { return stale(id) };
    if off % 4 != 0 || off.saturating_add(body.len() as u64) > *len {
        return fail(9, format!("write {off}+{} of {len} bytes (offset: a multiple of 4)", body.len()));
    }
    let mut data = body.to_vec();
    data.resize((pad4(body.len() as u64).min(buf.size() - off)) as usize, 0);
    let (d, q) = g.dev().map(|d| (d.device.clone(), d.queue.clone())).expect("open");
    match scoped(&d, || q.write_buffer(buf, off, &data)) {
        Ok(()) => done(0, ""),
        Err(r) => r,
    }
}

/// The view of `tex` for a kernel, with the declared dimension. The default dimension of wgpu depends
/// on the count of layers: it is D2 for an array of one layer.
pub fn kernel_view(tex: &wgpu::Texture, dim: wgpu::TextureViewDimension) -> wgpu::TextureView {
    tex.create_view(&wgpu::TextureViewDescriptor { dimension: Some(dim), ..Default::default() })
}

/// The descriptor of the texture of `t`, with `COPY_DST` for its bytes (`filled`).
fn create_texture(d: &wgpu::Device, t: &TextureSpec, filled: bool) -> wgpu::Texture {
    d.create_texture(&wgpu::TextureDescriptor {
        label: Some("boink texture"),
        size: wgpu::Extent3d { width: t.w, height: t.h, depth_or_array_layers: t.slices(0) },
        mip_level_count: t.mips,
        sample_count: t.samples,
        dimension: if t.dim == "D3" { wgpu::TextureDimension::D3 } else { wgpu::TextureDimension::D2 },
        format: t.format.f,
        usage: texture_usage(t.usage) | if filled { wgpu::TextureUsages::COPY_DST } else { wgpu::TextureUsages::empty() },
        view_formats: &[],
    })
}

/// Kind 131: `num` WIDTH * 2^32 + HEIGHT, `body` the bytes of 6.4 (levels, slices, tight rows).
/// With a tenth field "SURFACE SCALE" it is `follow!`.
fn texture(g: &mut Gpu, num: u64, text: &str, body: &[u8]) -> Reply {
    if let Some(of) = text.split('\t').nth(9) {
        return follow(g, of, text);
    }
    let Some(t) = TextureSpec::parse(num, text) else { return fail(9, format!("texture {text:?}")) };
    let owner = owner_of(text.split('\t').nth(3).unwrap_or(""));
    let name = text.split('\t').next().unwrap_or("");
    let (d, q) = g.dev().map(|d| (d.device.clone(), d.queue.clone())).expect("open");
    if let Some(why) = t.unsupported(body.len(), d.features()) {
        return fail(3, format!("{name}: {why} on blitz"));
    }
    if t.format.block > 1 && (t.w % t.format.block != 0 || t.h % t.format.block != 0) {
        return fail(9, format!("a {}x{} texture of blocks of {block}x{block}", t.w, t.h, block = t.format.block));
    }
    let len: usize = (0..t.sent()).map(|i| t.level_len(i)).sum();
    if !body.is_empty() && body.len() != len {
        return fail(9, format!("{} bytes for a {name} texture of {len} bytes", body.len()));
    }
    let made = scoped(&d, || {
        let tex = create_texture(&d, &t, !body.is_empty());
        // write_texture takes tight rows: the 256-byte row alignment is for buffer copies only.
        let (mut off, mut made) = (0, Vec::new());
        for i in 0..if body.is_empty() { 0 } else { t.mips } {
            let bytes: &[u8] = if i < t.sent() {
                &body[off..off + t.level_len(i)]
            } else {
                let prev: &[u8] = if made.is_empty() { &body[..t.level_len(0)] } else { &made };
                made = halve(prev, level(t.w, i - 1), level(t.h, i - 1), t.slices(i - 1), t.dim == "D3", t.format.px, t.format.srgb);
                &made
            };
            off += bytes.len();
            let at = wgpu::TexelCopyTextureInfo { texture: &tex, mip_level: i, origin: wgpu::Origin3d::ZERO, aspect: wgpu::TextureAspect::All };
            let (x, y) = t.blocks(i);
            let rows = wgpu::TexelCopyBufferLayout { offset: 0, bytes_per_row: Some(x * t.format.px), rows_per_image: Some(y) };
            q.write_texture(at, bytes, rows, t.extent(i));
        }
        tex
    });
    match made {
        Ok(tex) => done(g.add(Obj::Texture { tex, dim: t.view_dimension(), version: 0, follow: None }, owner), ""),
        Err(r) => r,
    }
}

/// The side of a `follow!` texture of a surface side of `n` pixels: rounded down, at least 1.
fn scaled(n: u32, scale: f32) -> u32 {
    ((f64::from(n) * f64::from(scale)).floor() as u32).max(1)
}

/// The levels of a full mip chain of a `w` by `h` texture.
fn full_mips(w: u32, h: u32) -> u32 {
    w.max(h).max(1).ilog2() + 1
}

/// Kind 131 of `follow!`: `of` is "SURFACE SCALE". The answer's text is the size, "W\tH".
fn follow(g: &mut Gpu, of: &str, text: &str) -> Reply {
    let w: Vec<&str> = text.split('\t').collect();
    let mut of = of.split(' ');
    let surface = of.next().and_then(|v| v.parse::<u64>().ok()).unwrap_or(0);
    let scale = of.next().and_then(|v| v.parse::<f32>().ok()).filter(|s| *s > 0.0 && s.is_finite());
    let Some(scale) = scale else { return fail(9, format!("texture {text:?}")) };
    let Some((Obj::Surface(sf), _)) = g.h.get(&surface) else { return stale(surface) };
    let (tw, th) = (scaled(sf.w, scale), scaled(sf.h, scale));
    // The format of the surface is the format of every surface texture here.
    let screen = w[0] == "Screen";
    let plain = if screen { text.replacen("Screen", "Rgba8", 1) } else { text.to_string() };
    let Some(spec) = TextureSpec::parse(u64::from(tw) << 32 | u64::from(th), &plain) else { return fail(9, format!("texture {text:?}")) };
    let d = g.dev().map(|d| d.device.clone()).expect("open");
    if let Some(why) = spec.unsupported(0, d.features()) {
        return fail(3, format!("{}: {why} on blitz", w[0]));
    }
    if spec.format.block > 1 {
        return fail(3, format!("{}: a compressed format does not follow a surface on blitz", w[0]));
    }
    if spec.mips > full_mips(tw, th) {
        return fail(9, format!("{} mips, the full chain is {}", spec.mips, full_mips(tw, th)));
    }
    match scoped(&d, || create_texture(&d, &spec, false)) {
        Ok(tex) => {
            let dim = spec.view_dimension();
            let follow = Some(Box::new(Follow { surface, scale, spec }));
            done(g.add(Obj::Texture { tex, dim, version: 0, follow }, Owner::Surface(surface)), format!("{tw}\t{th}"))
        }
        Err(r) => r,
    }
}

/// Before a command list: each `follow!` texture whose surface has another size is made again,
/// and so are the bind groups that name it.
fn sync_follows() {
    with(|g| {
        let Some(d) = g.dev().map(|d| d.device.clone()) else { return };
        let stale: Vec<(u64, u32, u32)> = g
            .h
            .iter()
            .filter_map(|(id, (o, _))| {
                let Obj::Texture { tex, follow: Some(f), .. } = o else { return None };
                let Some((Obj::Surface(s), _)) = g.h.get(&f.surface) else { return None };
                let (w, h) = (scaled(s.w, f.scale), scaled(s.h, f.scale));
                ((w, h) != (tex.width(), tex.height())).then_some((*id, w, h))
            })
            .collect();
        for (id, w, h) in stale {
            let version = g.version + 1;
            let Some((Obj::Texture { tex, version: held, follow: Some(f), .. }, _)) = g.h.get_mut(&id) else { continue };
            let spec = TextureSpec { w, h, mips: f.spec.mips.min(full_mips(w, h)), ..f.spec.clone() };
            // A size the device cannot make keeps the old texture: the pass then reports it.
            let Ok(new) = scoped(&d, || create_texture(&d, &spec, false)) else { continue };
            (*tex, *held) = (new, version as u32);
            let tex = tex.clone();
            g.version = version;
            g.evict(id);
            for (o, _) in g.h.values_mut() {
                if let Obj::Group { group, parts, .. } = o {
                    if let Some(new) = parts.retexture(&d, id, &tex) {
                        *group = new;
                    }
                }
            }
        }
    });
}

/// Kind 125: check the bindings, record and submit the pass, then wait for the GPU.
fn dispatch(pid: u64, text: &str, io: &mut dyn TaskIo) -> Reply {
    let submitted = on_main(|| {
        with(|g| -> Result<(wgpu::Device, wgpu::SubmissionIndex), Reply> {
            let Some((Obj::Pipeline { p, wg, binds, .. }, _)) = g.h.get(&pid) else { return Err(stale(pid)) };
            let (list, n) = text.split_once('\t').unwrap_or((text, "1"));
            let ids: Vec<u64> = if list.is_empty() { Vec::new() } else { list.split(',').map(|s| s.parse().unwrap_or(0)).collect() };
            let items: Vec<u64> = n.split(' ').map(|s| s.parse().unwrap_or(0)).collect();
            if ids.len() != binds.len() {
                return Err(fail(9, format!("{} resources for {} bindings", ids.len(), binds.len())));
            }
            let mut views = Vec::new();
            for (id, (slot, access, stride)) in ids.iter().zip(binds) {
                let Some((x, _)) = g.h.get(id) else { return Err(stale(*id)) };
                match (x, access.as_str()) {
                    (Obj::Buffer { len, .. }, "r" | "rw") if *stride > 0 && len % stride != 0 => {
                        return Err(fail(9, format!("binding {slot}: {len} bytes is not a multiple of the stride {stride}")));
                    }
                    (Obj::Buffer { .. }, "r" | "rw") => views.push(None),
                    (Obj::Texture { tex: t, dim, .. }, "s") => views.push(Some(kernel_view(t, *dim))),
                    (Obj::Surface(s), "s") if !s.target => views.push(Some(s.tex.create_view(&Default::default()))),
                    (Obj::Buffer { .. } | Obj::Texture { .. } | Obj::Surface(_), _) => return Err(fail(9, format!("binding {slot}: a resource of the wrong kind for access {access}"))),
                    _ => return Err(stale(*id)),
                }
            }
            let groups = [items.first().copied().unwrap_or(1).div_ceil(*wg as u64), items.get(1).copied().unwrap_or(1), items.get(2).copied().unwrap_or(1)];
            let d = g.dev().map(|d| (d.device.clone(), d.queue.clone())).expect("open");
            let max = d.0.limits().max_compute_workgroups_per_dimension as u64;
            if groups.iter().any(|x| *x > max) {
                return Err(fail(9, format!("{n} items need {} by {} by {} workgroups, over {max} in one dimension", groups[0], groups[1], groups[2])));
            }
            let entries: Vec<wgpu::BindGroupEntry> = ids
                .iter()
                .zip(binds)
                .zip(&views)
                .map(|((id, (slot, ..)), v)| wgpu::BindGroupEntry {
                    binding: *slot,
                    resource: match (v, g.h.get(id)) {
                        (Some(v), _) => wgpu::BindingResource::TextureView(v),
                        (None, Some((Obj::Buffer { buf, .. }, _))) => buf.as_entire_binding(),
                        _ => unreachable!("checked above"),
                    },
                })
                .collect();
            let (dev, q) = d;
            let index = scoped(&dev, || {
                let group = dev.create_bind_group(&wgpu::BindGroupDescriptor { label: None, layout: &p.get_bind_group_layout(0), entries: &entries });
                let mut e = dev.create_command_encoder(&Default::default());
                {
                    let mut pass = e.begin_compute_pass(&Default::default());
                    pass.set_pipeline(p);
                    pass.set_bind_group(0, &group, &[]);
                    if groups.iter().all(|x| *x > 0) {
                        pass.dispatch_workgroups(groups[0] as u32, groups[1] as u32, groups[2] as u32);
                    }
                }
                q.submit([e.finish()])
            })?;
            Ok((dev, index))
        })
    });
    let (device, index) = match submitted {
        Ok(x) => x,
        Err(r) => return r,
    };
    let tx = on_main(|| with(poller));
    let mut job = Some((device, index));
    let r = io.wait(&mut |w, q| {
        if let Some((device, index)) = job.take() {
            let then = move |_| q.push(Completion::new(w, 200, 0, Vec::new(), Vec::new()));
            let _ = tx.send(Job { device, index, then: Some(Box::new(then)) });
        }
    });
    match r {
        None => canceled(),
        Some(_) => done(0, ""),
    }
}

/// Kind 126: copy the range into a mapping buffer, wait for its mapping, copy the bytes out.
fn read(id: u64, text: &str, io: &mut dyn TaskIo) -> Reply {
    let mut w = text.split('\t').map(|s| s.trim().parse::<u64>().unwrap_or(u64::MAX));
    let (off, len) = (w.next().unwrap_or(0), w.next().unwrap_or(0));
    let made = on_main(|| {
        with(|g| -> Result<(wgpu::Buffer, wgpu::Device, wgpu::SubmissionIndex), Reply> {
            let Some((Obj::Buffer { buf, len: blen }, _)) = g.h.get(&id) else { return Err(stale(id)) };
            if off % 4 != 0 || off.saturating_add(len) > *blen {
                return Err(fail(9, format!("read {off}+{len} of {blen} bytes (offset: a multiple of 4)")));
            }
            let (d, q) = g.dev().map(|d| (d.device.clone(), d.queue.clone())).expect("open");
            let size = pad4(len);
            scoped(&d, || {
                let tmp = d.create_buffer(&wgpu::BufferDescriptor { label: Some("boink read"), size, usage: wgpu::BufferUsages::MAP_READ | wgpu::BufferUsages::COPY_DST, mapped_at_creation: false });
                let mut e = d.create_command_encoder(&Default::default());
                e.copy_buffer_to_buffer(buf, off, &tmp, 0, size.min(buf.size() - off));
                let index = q.submit([e.finish()]);
                (tmp, d.clone(), index)
            })
        })
    });
    let (tmp, device, index) = match made {
        Ok(x) => x,
        Err(r) => return r,
    };
    let tx = on_main(|| with(poller));
    let mut job = Some((device, index));
    let map = tmp.clone();
    let r = io.wait(&mut |w, q| {
        let Some((device, index)) = job.take() else { return };
        let q2 = q.clone();
        on_main(|| {
            map.map_async(wgpu::MapMode::Read, .., move |res| {
                let status = if res.is_ok() { 200 } else { 11 };
                q2.push(Completion::new(w, status, 0, Vec::new(), Vec::new()));
            })
        });
        let _ = tx.send(Job { device, index, then: None });
    });
    let out = on_main(|| match &r {
        Some(c) if c.status == 200 => {
            let bytes = tmp.get_mapped_range(..).map(|v| v[..len as usize].to_vec());
            tmp.unmap();
            with(|g| g.dead.push(Obj::Staging { _buf: tmp.clone() }));
            match bytes {
                Ok(b) => Reply { status: 200, num: 0, text: Vec::new(), body: b },
                Err(e) => fail(11, e.to_string()),
            }
        }
        _ => {
            with(|g| g.dead.push(Obj::Staging { _buf: tmp.clone() }));
            if r.is_none() { canceled() } else { fail(11, "the read's mapping failed") }
        }
    });
    drop(map);
    drop(tmp);
    out
}

/// "W\tH", and for a `Target` surface the format of its texture.
fn surface_reply(id: u64, s: &Surf) -> Reply {
    let format = if s.target { "\trgba8unorm" } else { "" };
    done(id, format!("{}\t{}{format}", s.w, s.h))
}

/// The answer for the surface `id` of a name opened before: a name is Storage or Target, not both.
fn shown(id: u64, s: &Surf, target: bool, name: &str) -> Reply {
    if s.target == target || mutant("render-two-modes") {
        surface_reply(id, s)
    } else if s.target {
        fail(9, format!("\"{name}\" is a Target surface"))
    } else {
        fail(9, format!("\"{name}\" is a Storage surface"))
    }
}

/// A surface texture of `w` by `h` on `d`, with the old picture where it fits.
fn surface_texture(d: &wgpu::Device, q: &wgpu::Queue, w: u32, h: u32, old: Option<(&wgpu::Texture, u32, u32)>) -> Result<wgpu::Texture, Reply> {
    if std::env::var_os("BOINK_LOG_TIMING").is_some() {
        eprintln!("[host] gpu surface: new {w}x{h} texture");
    }
    scoped(d, || {
        let tex = d.create_texture(&wgpu::TextureDescriptor {
            label: Some("boink gpu surface"),
            size: wgpu::Extent3d { width: w, height: h, depth_or_array_layers: 1 },
            mip_level_count: 1,
            sample_count: 1,
            dimension: wgpu::TextureDimension::D2,
            format: wgpu::TextureFormat::Rgba8Unorm,
            usage: SURFACE_USAGES,
            view_formats: &[],
        });
        if let Some((o, ow, oh)) = old {
            let mut e = d.create_command_encoder(&Default::default());
            e.copy_texture_to_texture(o.as_image_copy(), tex.as_image_copy(), wgpu::Extent3d { width: ow.min(w), height: oh.min(h), depth_or_array_layers: 1 });
            q.submit([e.finish()]);
        }
        tex
    })
}

/// Kinds 128 and 133 (`target`): the surface of `name`; waits until its canvas is laid out.
fn surface(name: &str, target: bool, io: &mut dyn TaskIo) -> Reply {
    let mut number = None;
    loop {
        let r = on_main(|| {
            if let Some(r) = with(|g| g.names.get(name).copied().and_then(|id| match g.h.get(&id) {
                Some((Obj::Surface(s), _)) => Some(shown(id, s, target, name)),
                _ => None,
            })) {
                return Some(r);
            }
            let id = *number.get_or_insert_with(|| with(Gpu::reserve));
            let (k, node) = find(name)?;
            let (w, h) = size_of(k, node, name)?;
            with(|g| {
                if g.windowed {
                    let Some((wi, wd)) = g.windows.get(&k) else { return None };
                    if g.dev().is_some_and(|d| !d.is(wi, wd)) {
                        return Some(fail(3, format!("the canvas \"{name}\" is in window {k}, which has a GPU device of its own (BOINK_SHARED_GPU=0): a GPU surface must be on the app's device")));
                    }
                }
                let (d, q) = g.dev().map(|d| (d.device.clone(), d.queue.clone())).expect("open");
                let tex = match surface_texture(&d, &q, w, h, None) {
                    Ok(t) => t,
                    Err(r) => return Some(r),
                };
                g.version += 1;
                let s = Surf { name: name.to_string(), win: k, node, tex, w, h, version: g.version, seen: None, owned: Vec::new(), target, resize: Vec::new(), frames: Vec::new() };
                let r = surface_reply(id, &s);
                g.put(id, Obj::Surface(Box::new(s)), Owner::App);
                g.names.insert(name.to_string(), id);
                if let Some(v) = crate::ui::win(k) {
                    use blitz_traits::shell::ShellProvider;
                    v.shell.request_redraw();
                }
                Some(r)
            })
        });
        if let Some(r) = r {
            return r;
        }
        if !io.sleep(FRAME_MS) {
            return canceled();
        }
    }
}

/// Kind 129: wait until the size of surface `id` is not `known` ("W\tH"); a new texture then.
fn resized(id: u64, known: &str, io: &mut dyn TaskIo) -> Reply {
    let mut k = known.split('\t').map(|s| s.trim().parse::<u32>().unwrap_or(0));
    let known = (k.next().unwrap_or(0), k.next().unwrap_or(0));
    loop {
        let now = on_main(|| {
            let (k, node, name) = with(|g| match g.h.get(&id) {
                Some((Obj::Surface(s), _)) => Ok((s.win, s.node, s.name.clone())),
                _ => Err(stale(id)),
            })?;
            let size = size_of(k, node, &name);
            with(|g| {
                let (d, q) = g.dev().map(|d| (d.device.clone(), d.queue.clone())).expect("open");
                if size.is_some_and(|now| g.h.get(&id).is_some_and(|(o, _)| matches!(o, Obj::Surface(s) if (s.w, s.h) != now))) {
                    g.evict(id);
                }
                let Some((Obj::Surface(s), _)) = g.h.get_mut(&id) else { return Err(stale(id)) };
                match size {
                    Some((w, h)) if (w, h) != (s.w, s.h) => {
                        s.tex = surface_texture(&d, &q, w, h, Some((&s.tex, s.w, s.h)))?;
                        (s.w, s.h, s.seen) = (w, h, None);
                        g.version += 1;
                        s.version = g.version;
                        if let Some(v) = crate::ui::win(k) {
                            use blitz_traits::shell::ShellProvider;
                            v.shell.request_redraw();
                        }
                        Ok(Some(surface_reply(id, s)))
                    }
                    _ if (s.w, s.h) != known => Ok(Some(surface_reply(id, s))),
                    _ => Ok(None),
                }
            })
        });
        match now {
            Err(r) => return r,
            Ok(Some(r)) => return r,
            Ok(None) => {}
        }
        let r = io.wait(&mut |w, q| {
            on_main(|| {
                with(|g| match g.h.get_mut(&id) {
                    Some((Obj::Surface(s), _)) => s.resize.push((w, q.clone())),
                    _ => q.push(Completion::new(w, 9, 0, Vec::new(), Vec::new())),
                })
            })
        });
        if r.is_none() {
            return canceled();
        }
    }
}

/// Kind 130: a window: redraw the canvas's window and answer after it painted; no window:
/// one frame.
fn frame(id: u64, io: &mut dyn TaskIo) -> Reply {
    let windowed = on_main(|| {
        with(|g| match g.h.get(&id) {
            Some((Obj::Surface(s), _)) if !s.target => Ok(g.windowed),
            _ => Err(stale(id)),
        })
    });
    match windowed {
        Err(r) => r,
        Ok(false) => {
            if io.sleep(FRAME_MS) {
                done(0, "")
            } else {
                canceled()
            }
        }
        Ok(true) => {
            let r = io.wait(&mut |w, q| {
                on_main(|| {
                    with(|g| match g.h.get_mut(&id) {
                        Some((Obj::Surface(s), _)) => {
                            s.frames.push((w, q.clone()));
                            if let Some(v) = crate::ui::win(s.win) {
                                use blitz_traits::shell::ShellProvider;
                                v.shell.request_redraw();
                            }
                        }
                        _ => q.push(Completion::new(w, 9, 0, Vec::new(), Vec::new())),
                    })
                })
            });
            match r {
                None => canceled(),
                Some(c) if c.status == 200 => done(0, ""),
                Some(_) => stale(id),
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn owners_usages_and_formats_follow_the_wire() {
        assert!(owner_of("task") == Owner::Task);
        assert!(owner_of("app") == Owner::App);
        assert!(owner_of("surface 7") == Owner::Surface(7));
        assert!(owner_of("") == Owner::App);
        assert_eq!(buffer_usage(1 | 32), wgpu::BufferUsages::STORAGE | wgpu::BufferUsages::COPY_DST | wgpu::BufferUsages::COPY_SRC);
        assert_eq!(texture_usage(2 | 8), wgpu::TextureUsages::STORAGE_BINDING | wgpu::TextureUsages::COPY_SRC);
        assert_eq!(format_of("Rgba16Float").map(|f| (f.f, f.px)), Some((wgpu::TextureFormat::Rgba16Float, 8)));
        assert_eq!(format_of("Bgra8Srgb").map(|f| f.f), Some(wgpu::TextureFormat::Bgra8UnormSrgb));
        assert!(format_of("rgba8unorm").is_none());
        assert_eq!(buffer_usage(64), wgpu::BufferUsages::INDIRECT | wgpu::BufferUsages::COPY_DST | wgpu::BufferUsages::COPY_SRC);
        assert_eq!((pad4(0), pad4(5), pad4(8)), (4, 8, 8));
    }

    #[test]
    fn limits_take_the_adapters_buffer_limits() {
        let a = wgpu::Limits { max_buffer_size: 1 << 33, max_storage_buffer_binding_size: 1 << 31, ..wgpu::Limits::default() };
        let l = limits(&a);
        assert_eq!((l.max_buffer_size, l.max_storage_buffer_binding_size), (1 << 33, 1 << 31));
        assert_eq!(l.max_compute_workgroups_per_dimension, wgpu::Limits::default().max_compute_workgroups_per_dimension);
    }

    #[test]
    fn kind_131_text_layout_and_status_3_rules() {
        let t = |num: u64, text: &str| TextureSpec::parse(num, text);
        let layered = t((2 << 32) | 2, "R8\t1\t2\tapp\tD2Array\t2\t1\t1\t0").unwrap();
        assert_eq!((layered.level_len(0), layered.level_len(1)), (8, 2));
        let volume = t((2 << 32) | 2, "R8\t1\t2\tapp\tD3\t1\t2\t1\t0").unwrap();
        assert_eq!((volume.level_len(0), volume.level_len(1)), (8, 1));
        assert_eq!(t((2 << 32) | 2, "Rg8\t1\t1\tapp\tCube\t1\t1\t1\t0").unwrap().level_len(0), 48);
        assert_eq!(t((4 << 32) | 2, "Rgba8\t1\t3\tapp\tD2\t1\t1\t1\t1").unwrap().sent(), 1);
        assert!(t((2 << 32) | 2, "rgba8unorm\t1\t1\tapp").is_none());
        assert!(t((2 << 32) | 2, "R8\t1\t0\tapp\tD2\t1\t1\t1\t0").is_none());
        assert!(t((2 << 32) | 2, "R8\t1\t1\tapp\tD4\t1\t1\t1\t0").is_none());
        assert!(t(2, "R8\t1\t1\tapp\tD2\t1\t1\t1\t0").is_none());
        let un = |num: u64, text: &str, len: usize| t(num, text).unwrap().unsupported(len, wgpu::Features::empty()).is_some();
        assert!(!un((1 << 32) | 1, "Depth32\t5\t1\ttask\tD2\t1\t1\t1\t0", 0));
        assert!(un((1 << 32) | 1, "Depth32\t1\t1\ttask\tD2\t1\t1\t1\t0", 4));
        assert!(un((2 << 32) | 2, "R8\t2\t1\ttask\tD2\t1\t1\t1\t0", 0));
        assert!(!un((2 << 32) | 2, "Rgba8\t2\t1\ttask\tD2\t1\t1\t1\t0", 0));
        assert!(un((2 << 32) | 2, "Rgba8\t4\t1\ttask\tD2\t1\t1\t2\t0", 0));
        assert!(!un((2 << 32) | 2, "Rgba8\t4\t1\ttask\tD2\t1\t1\t4\t0", 0));
        assert!(un((2 << 32) | 2, "Rgba32Float\t4\t1\ttask\tD2\t1\t1\t4\t0", 0));
        assert!(un((2 << 32) | 2, "R32Float\t1\t2\ttask\tD2\t1\t1\t1\t1", 16));
        assert!(!un((2 << 32) | 2, "R8\t1\t2\ttask\tD2\t1\t1\t1\t1", 4));
    }

    #[test]
    fn compressed_formats_count_blocks_and_need_their_feature() {
        use wgpu::Features as F;
        let t = |num: u64, text: &str| TextureSpec::parse(num, text).unwrap();
        let bc = t((8 << 32) | 8, "Bc7\t1\t3\tapp\tD2\t1\t1\t1\t0");
        // Levels of 8, 4 and 2 texels: 4, 1 and 1 blocks of 16 bytes.
        assert_eq!((bc.level_len(0), bc.level_len(1), bc.level_len(2)), (64, 16, 16));
        assert_eq!((bc.extent(2).width, bc.extent(2).height), (4, 4));
        assert!(bc.unsupported(96, F::empty()).is_some());
        assert!(bc.unsupported(96, F::TEXTURE_COMPRESSION_BC).is_none());
        let drawn = t((8 << 32) | 8, "Astc4x4\t4\t1\tapp\tD2\t1\t1\t1\t0");
        assert!(drawn.unsupported(0, F::TEXTURE_COMPRESSION_ASTC).is_some());
        let small = t((4 << 32) | 4, "Rg11b10Float\t4\t1\tapp\tD2\t1\t1\t4\t0");
        assert!(small.unsupported(0, F::empty()).is_some());
        assert!(small.unsupported(0, F::RG11B10UFLOAT_RENDERABLE).is_none());
        assert!(t((4 << 32) | 4, "Rg11b10Float\t1\t1\tapp\tD2\t1\t1\t1\t0").unsupported(64, F::empty()).is_none());
    }

    #[test]
    fn a_follow_size_is_rounded_down_and_at_least_1() {
        assert_eq!([scaled(64, 0.5), scaled(65, 0.5), scaled(64, 0.001), scaled(48, 1.0)], [32, 32, 1, 48]);
        assert_eq!([full_mips(1, 1), full_mips(64, 48), full_mips(3, 2)], [1, 7, 2]);
    }

    #[test]
    fn halve_is_the_mean_of_2_by_2_texels_srgb_in_linear_light() {
        assert_eq!(halve(&[0, 100, 200, 100], 2, 2, 1, false, 1, false), vec![100]);
        assert_eq!(halve(&[10, 30, 90], 3, 1, 1, false, 1, false), vec![20]);
        assert_eq!(halve(&[4, 4, 4, 4, 8, 8, 8, 8], 2, 2, 2, false, 1, false), vec![4, 8]);
        assert_eq!(halve(&[0, 0, 0, 0, 8, 8, 8, 8], 2, 2, 2, true, 1, false), vec![4]);
        let bw = [0, 0, 0, 0, 255, 255, 255, 255, 0, 0, 0, 0, 255, 255, 255, 255];
        assert_eq!(halve(&bw, 2, 2, 1, false, 4, true), vec![188, 188, 188, 128]);
    }
}
