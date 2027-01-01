//! The render kinds 132, 134 and 135 of core `Render` on Blitz (docs/design/gpu-game-design.md
//! 5.2): the port of platforms/web/www/render.js on the handle table of `gpu_compute.rs`. Kind 133
//! (the `Target` surface of a `<canvas data-gpu>`) is in `gpu_compute.rs` with kind 128, and the
//! render records of a command list are in `game.rs`. `Screen` is `Rgba8Unorm`, the format of
//! every surface texture (Vello's).

use crate::gpu_compute::{Gpu, Obj, Owner, Reply, done, fail, scoped};
use crate::store::mutant;

/// The format of a surface texture, and of `Screen` in a pipeline.
pub(crate) const SCREEN: wgpu::TextureFormat = wgpu::TextureFormat::Rgba8Unorm;

#[derive(Clone, Copy, PartialEq)]
pub(crate) enum SlotKind {
    Uniform,
    Storage,
    Texture,
    TextureArray,
    TextureDepth,
    Sampler,
    CompareSampler,
}

/// One slot of a group of a pipeline.
#[derive(Clone, Copy)]
pub(crate) struct Slot {
    binding: u32,
    stages: wgpu::ShaderStages,
    kind: SlotKind,
    min_size: u64,
    dynamic: bool,
}

fn device(g: &Gpu) -> wgpu::Device {
    g.dev().map(|d| d.device.clone()).expect("open")
}

fn compare(name: &str) -> Option<wgpu::CompareFunction> {
    use wgpu::CompareFunction as C;
    Some(match name {
        "Less" => C::Less,
        "LessEqual" => C::LessEqual,
        "Equal" => C::Equal,
        "GreaterEqual" => C::GreaterEqual,
        "Greater" => C::Greater,
        "NotEqual" => C::NotEqual,
        "Always" => C::Always,
        "Never" => C::Never,
        _ => return None,
    })
}

/// Kind 132: `text` "FILTER\tWRAP_U\tWRAP_V\tWRAP_W\tCOMPARE\tANISOTROPY\tLOD_MIN\tLOD_MAX\tMARK".
pub(crate) fn sampler(g: &mut Gpu, text: &str) -> Reply {
    let w: Vec<&str> = text.split('\t').collect();
    let at = |i: usize| w.get(i).copied().unwrap_or("");
    let filter = if at(0) == "Linear" { wgpu::FilterMode::Linear } else { wgpu::FilterMode::Nearest };
    let wrap = |i: usize| match at(i) {
        "Repeat" => wgpu::AddressMode::Repeat,
        "Mirror" => wgpu::AddressMode::MirrorRepeat,
        _ => wgpu::AddressMode::ClampToEdge,
    };
    let d = device(g);
    let made = scoped(&d, || {
        d.create_sampler(&wgpu::SamplerDescriptor {
            label: Some("boink sampler"),
            address_mode_u: wrap(1),
            address_mode_v: wrap(2),
            address_mode_w: wrap(3),
            mag_filter: filter,
            min_filter: filter,
            mipmap_filter: if at(0) == "Linear" { wgpu::MipmapFilterMode::Linear } else { wgpu::MipmapFilterMode::Nearest },
            lod_min_clamp: at(6).parse().unwrap_or(0.0),
            lod_max_clamp: at(7).parse().unwrap_or(32.0),
            compare: compare(at(4)),
            anisotropy_clamp: at(5).parse().unwrap_or(1),
            border_color: None,
        })
    });
    match made {
        Ok(s) => done(g.add(Obj::Sampler(s), Owner::App), ""),
        Err(r) => r,
    }
}

/// The shape of kind 134 (the lines of packages/core/Render.roc `shape_text`).
#[derive(Default)]
struct Shape<'a> {
    vertex: &'a str,
    /// The number of samples of the targets.
    samples: u32,
    /// The depth bias: constant and slope.
    bias: (i32, f32),
    fragment: &'a str,
    topology: &'a str,
    cull: &'a str,
    depth: Vec<&'a str>,
    buffers: Vec<(u64, bool, Vec<wgpu::VertexAttribute>)>,
    targets: Vec<(&'a str, &'a str)>,
    groups: Vec<Vec<Slot>>,
}

fn vertex_format(name: &str) -> Option<wgpu::VertexFormat> {
    use wgpu::VertexFormat as F;
    Some(match name {
        "F32" => F::Float32,
        "F32x2" => F::Float32x2,
        "F32x3" => F::Float32x3,
        "F32x4" => F::Float32x4,
        "U32" => F::Uint32,
        "U8x4" => F::Uint8x4,
        "U8x4Norm" => F::Unorm8x4,
        "U16x2" => F::Uint16x2,
        "U16x2Norm" => F::Unorm16x2,
        "I16x2Norm" => F::Snorm16x2,
        "I16x4Norm" => F::Snorm16x4,
        _ => return None,
    })
}

/// The shape of the lines; None for a word that is not of `shape_text`.
fn parse(text: &str) -> Option<Shape<'_>> {
    let mut s = Shape { samples: 1, ..Shape::default() };
    for line in text.split('\n') {
        let w: Vec<&str> = line.split('\t').collect();
        let at = |i: usize| w.get(i).copied().unwrap_or("");
        match at(0) {
            "vertex" => s.vertex = at(1),
            "fragment" => s.fragment = at(1),
            "topology" => s.topology = at(1),
            "cull" => s.cull = at(1),
            "depth" => s.depth = w[1..].to_vec(),
            "samples" => s.samples = at(1).parse().ok()?,
            "bias" => s.bias = (at(1).parse().ok()?, at(2).parse().ok()?),
            "buffer" => {
                let mut list = Vec::new();
                for a in at(3).split(',').filter(|a| !a.is_empty()) {
                    let mut f = a.split(':');
                    let shader_location = f.next()?.parse().ok()?;
                    let format = vertex_format(f.next()?)?;
                    let offset = f.next()?.parse().ok()?;
                    list.push(wgpu::VertexAttribute { format, offset, shader_location });
                }
                s.buffers.push((at(1).parse().ok()?, at(2) == "PerInstance", list));
            }
            "target" => s.targets.push((at(1), at(2))),
            "group" => s.groups.push(Vec::new()),
            "slot" => {
                let stages = match at(2) {
                    "Vertex" => wgpu::ShaderStages::VERTEX,
                    "Fragment" => wgpu::ShaderStages::FRAGMENT,
                    _ => wgpu::ShaderStages::VERTEX_FRAGMENT,
                };
                let kind = match at(3) {
                    "Uniform" => SlotKind::Uniform,
                    "Storage" => SlotKind::Storage,
                    "Texture2d" => SlotKind::Texture,
                    "Texture2dArray" => SlotKind::TextureArray,
                    "TextureDepth" => SlotKind::TextureDepth,
                    "Sampler" => SlotKind::Sampler,
                    "CompareSampler" => SlotKind::CompareSampler,
                    _ => return None,
                };
                let slot = Slot { binding: at(1).parse().ok()?, stages, kind, min_size: at(4).parse().unwrap_or(0), dynamic: kind == SlotKind::Uniform && at(5) == "1" };
                s.groups.last_mut()?.push(slot);
            }
            _ => return None,
        }
    }
    Some(s)
}

fn blend(mode: &str) -> Option<wgpu::BlendState> {
    use wgpu::BlendFactor as F;
    let state = |src, dst, alpha| wgpu::BlendState {
        color: wgpu::BlendComponent { src_factor: src, dst_factor: dst, operation: wgpu::BlendOperation::Add },
        alpha: wgpu::BlendComponent { src_factor: alpha, dst_factor: dst, operation: wgpu::BlendOperation::Add },
    };
    if mutant("render-no-blend") {
        return None;
    }
    match mode {
        "Alpha" => Some(state(F::SrcAlpha, F::OneMinusSrcAlpha, F::One)),
        "Premultiplied" => Some(state(F::One, F::OneMinusSrcAlpha, F::One)),
        "Add" => Some(state(F::One, F::One, F::One)),
        _ => None,
    }
}

fn layout_entry(s: &Slot) -> wgpu::BindGroupLayoutEntry {
    let buffer = |ty| wgpu::BindingType::Buffer { ty, has_dynamic_offset: s.dynamic, min_binding_size: std::num::NonZeroU64::new(s.min_size) };
    use wgpu::{SamplerBindingType as S, TextureSampleType as T, TextureViewDimension as V};
    let texture = |sample_type, view_dimension| wgpu::BindingType::Texture { sample_type, view_dimension, multisampled: false };
    let float = T::Float { filterable: true };
    let ty = match s.kind {
        SlotKind::Uniform => buffer(wgpu::BufferBindingType::Uniform),
        SlotKind::Storage => buffer(wgpu::BufferBindingType::Storage { read_only: true }),
        SlotKind::Texture => texture(float, V::D2),
        SlotKind::TextureArray => texture(float, V::D2Array),
        SlotKind::TextureDepth => texture(T::Depth, V::D2),
        SlotKind::Sampler => wgpu::BindingType::Sampler(S::Filtering),
        SlotKind::CompareSampler => wgpu::BindingType::Sampler(S::Comparison),
    };
    wgpu::BindGroupLayoutEntry { binding: s.binding, visibility: s.stages, ty, count: None }
}

/// Kind 134: `count` shapes, `body` for each the byte length of its WGSL (u32), of its text (u32),
/// the WGSL and the text. The answer's body has one u32 handle for each. The first shape that
/// fails is the reply. A body with another number of shapes makes no pipeline.
pub(crate) fn pipelines(g: &mut Gpu, count: u64, body: &[u8]) -> Reply {
    let mut shapes = Vec::new();
    let mut at = 0;
    while at < body.len() {
        let Some((source, shape, next)) = pair(body, at) else { break };
        shapes.push((source, shape));
        at = next;
    }
    if at != body.len() || shapes.len() as u64 != count {
        return fail(9, "a shape that is not of contract 1");
    }
    let mut ids = Vec::new();
    for (source, shape) in shapes {
        let r = pipeline(g, &source, &shape);
        if r.status != 200 {
            return r;
        }
        ids.extend_from_slice(&(r.num as u32).to_le_bytes());
    }
    Reply { status: 200, num: 0, text: Vec::new(), body: ids }
}

/// The WGSL and the shape text at byte `at` of a kind 134 body, and where the next pair starts.
fn pair(body: &[u8], at: usize) -> Option<(String, String, usize)> {
    let len = |at: usize| Some(u32::from_le_bytes(body.get(at..at + 4)?.try_into().ok()?) as usize);
    let (source, shape) = (len(at)?, len(at + 4)?);
    let from = at + 8;
    let text = |r: std::ops::Range<usize>| Some(String::from_utf8_lossy(body.get(r)?).into_owned());
    let end = from.checked_add(source)?.checked_add(shape)?;
    Some((text(from..from + source)?, text(from + source..end)?, end))
}

/// A render pipeline with explicit bind group layouts (for dynamic offsets), cached by its shape
/// and source.
fn pipeline(g: &mut Gpu, source: &str, text: &str) -> Reply {
    let key = format!("render\0{text}\0{source}");
    if let Some(id) = g.cache.get(&key).filter(|_| !mutant("render-no-cache")) {
        return done(*id, "");
    }
    let Some(shape) = parse(text) else { return fail(9, "a shape that is not of contract 1") };
    let d = device(g);
    if shape.targets.iter().any(|t| t.0 == "Rg11b10Float") && !d.features().contains(wgpu::Features::RG11B10UFLOAT_RENDERABLE) {
        return fail(3, "Rg11b10Float as a render target is not on this device");
    }
    let made = scoped(&d, || {
        let module = d.create_shader_module(wgpu::ShaderModuleDescriptor { label: Some("boink render"), source: wgpu::ShaderSource::Wgsl(source.into()) });
        let layouts: Vec<wgpu::BindGroupLayout> = shape
            .groups
            .iter()
            .map(|slots| {
                let entries: Vec<_> = slots.iter().map(layout_entry).collect();
                d.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor { label: None, entries: &entries })
            })
            .collect();
        // A group with no slot is not part of the pipeline layout, so a draw binds nothing there.
        let refs: Vec<Option<&wgpu::BindGroupLayout>> = layouts.iter().zip(&shape.groups).map(|(l, slots)| (!slots.is_empty()).then_some(l)).collect();
        let layout = d.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor { label: None, bind_group_layouts: &refs, immediate_size: 0 });
        let buffers: Vec<Option<wgpu::VertexBufferLayout>> = shape
            .buffers
            .iter()
            .map(|(stride, instanced, attributes)| {
                let step_mode = if *instanced { wgpu::VertexStepMode::Instance } else { wgpu::VertexStepMode::Vertex };
                Some(wgpu::VertexBufferLayout { array_stride: *stride, step_mode, attributes })
            })
            .collect();
        let targets: Vec<Option<wgpu::ColorTargetState>> = shape
            .targets
            .iter()
            .map(|(format, mode)| {
                let format = match *format {
                    "Screen" => SCREEN,
                    "Rgba8" => wgpu::TextureFormat::Rgba8Unorm,
                    "Rgba8Srgb" => wgpu::TextureFormat::Rgba8UnormSrgb,
                    "Rg11b10Float" => wgpu::TextureFormat::Rg11b10Ufloat,
                    _ => wgpu::TextureFormat::Rgba16Float,
                };
                Some(wgpu::ColorTargetState { format, blend: blend(mode), write_mask: wgpu::ColorWrites::ALL })
            })
            .collect();
        let topology = match shape.topology {
            "TriangleStrip" => wgpu::PrimitiveTopology::TriangleStrip,
            "Lines" => wgpu::PrimitiveTopology::LineList,
            "Points" => wgpu::PrimitiveTopology::PointList,
            _ => wgpu::PrimitiveTopology::TriangleList,
        };
        let cull_mode = match shape.cull {
            "Back" => Some(wgpu::Face::Back),
            "Front" => Some(wgpu::Face::Front),
            _ => None,
        };
        let depth_stencil = compare(shape.depth.first().copied().unwrap_or("")).map(|c| wgpu::DepthStencilState {
            format: wgpu::TextureFormat::Depth32Float,
            depth_write_enabled: Some(shape.depth.get(1) == Some(&"1")),
            depth_compare: Some(if mutant("render-no-depth-test") { wgpu::CompareFunction::Always } else { c }),
            stencil: Default::default(),
            bias: wgpu::DepthBiasState { constant: shape.bias.0, slope_scale: shape.bias.1, clamp: 0.0 },
        });
        let p = d.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
            label: Some("boink render"),
            layout: Some(&layout),
            vertex: wgpu::VertexState { module: &module, entry_point: Some(shape.vertex), compilation_options: Default::default(), buffers: &buffers },
            primitive: wgpu::PrimitiveState { topology, cull_mode, ..Default::default() },
            depth_stencil,
            multisample: wgpu::MultisampleState { count: shape.samples, ..Default::default() },
            // No entry and no target: the pipeline writes depth only.
            fragment: (!shape.fragment.is_empty() || !targets.is_empty()).then(|| wgpu::FragmentState { module: &module, entry_point: Some(shape.fragment), compilation_options: Default::default(), targets: &targets }),
            multiview_mask: None,
            cache: None,
        });
        (p, layouts)
    });
    match made {
        Ok((p, layouts)) => {
            let id = g.add(Obj::Render { p, layouts, groups: shape.groups, key: key.clone() }, Owner::App);
            g.cache.insert(key, id);
            done(id, "")
        }
        Err(r) => r,
    }
}

/// One resource of a bind group.
enum Part {
    Buffer(wgpu::Buffer, u64, u64),
    Sampler(wgpu::Sampler),
    /// The texture handle and the view of it that the slot takes.
    Texture(u64, SlotKind, wgpu::TextureView),
}

/// What a bind group was made of: it is made again when a `follow!` texture of it is.
pub(crate) struct Parts {
    layout: wgpu::BindGroupLayout,
    parts: Vec<(u32, Part)>,
}

impl Parts {
    fn group(&self, d: &wgpu::Device) -> wgpu::BindGroup {
        let entries: Vec<wgpu::BindGroupEntry> = self
            .parts
            .iter()
            .map(|(binding, part)| {
                let resource = match part {
                    Part::Buffer(buffer, offset, size) => wgpu::BindingResource::Buffer(wgpu::BufferBinding { buffer, offset: *offset, size: std::num::NonZeroU64::new(*size) }),
                    Part::Sampler(s) => wgpu::BindingResource::Sampler(s),
                    Part::Texture(_, _, v) => wgpu::BindingResource::TextureView(v),
                };
                wgpu::BindGroupEntry { binding: *binding, resource }
            })
            .collect();
        d.create_bind_group(&wgpu::BindGroupDescriptor { label: None, layout: &self.layout, entries: &entries })
    }

    /// The group with `tex` as the texture of handle `id`. None when it does not name `id`, or
    /// the new texture does not fit (the old group stays).
    pub(crate) fn retexture(&mut self, d: &wgpu::Device, id: u64, tex: &wgpu::Texture) -> Option<wgpu::BindGroup> {
        let mut named = false;
        for (_, part) in &mut self.parts {
            if let Part::Texture(of, kind, v) = part {
                if *of == id {
                    *v = view(tex, *kind);
                    named = true;
                }
            }
        }
        if !named {
            return None;
        }
        scoped(d, || self.group(d)).ok()
    }
}

/// The view of `tex` that a slot of `kind` takes.
fn view(tex: &wgpu::Texture, kind: SlotKind) -> wgpu::TextureView {
    let (dimension, aspect) = match kind {
        SlotKind::TextureArray => (Some(wgpu::TextureViewDimension::D2Array), wgpu::TextureAspect::All),
        SlotKind::TextureDepth => (None, wgpu::TextureAspect::DepthOnly),
        _ => (None, wgpu::TextureAspect::All),
    };
    tex.create_view(&wgpu::TextureViewDescriptor { dimension, aspect, ..Default::default() })
}

/// Kind 135: group `index` of pipeline `pid`, one line "Buf ID OFFSET SIZE", "Tex ID" or
/// "Samp ID" for each slot, in order.
pub(crate) fn group(g: &mut Gpu, pid: u64, index: &str, body: &[u8]) -> Reply {
    let Some((Obj::Render { layouts, groups, .. }, _)) = g.h.get(&pid) else { return fail(9, format!("stale or wrong handle {pid}")) };
    let index: usize = index.parse().unwrap_or(usize::MAX);
    let Some((slots, layout)) = groups.get(index).zip(layouts.get(index)) else { return fail(9, format!("the pipeline has no group {index}")) };
    let text = String::from_utf8_lossy(body);
    let lines: Vec<&str> = text.split('\n').filter(|l| !l.is_empty()).collect();
    if lines.len() != slots.len() {
        return fail(9, format!("{} entries for {} slots", lines.len(), slots.len()));
    }
    let mut parts = Vec::new();
    for (i, (slot, line)) in slots.iter().zip(&lines).enumerate() {
        let w: Vec<&str> = line.split('\t').collect();
        let num = |k: usize| w.get(k).and_then(|v| v.parse::<u64>().ok()).unwrap_or(0);
        let (want, type_name) = match slot.kind {
            SlotKind::Texture | SlotKind::TextureArray | SlotKind::TextureDepth => ("Tex", "texture"),
            SlotKind::Sampler | SlotKind::CompareSampler => ("Samp", "sampler"),
            SlotKind::Uniform | SlotKind::Storage => ("Buf", "buffer"),
        };
        let x = g.h.get(&num(1)).map(|x| &x.0).filter(|_| w.first() == Some(&want));
        let part = match (want, x) {
            // Its view is made in the error scope below.
            ("Tex", Some(Obj::Texture { tex, .. })) => Err((num(1), tex.clone())),
            ("Samp", Some(Obj::Sampler(s))) => Ok(Part::Sampler(s.clone())),
            ("Buf", Some(Obj::Buffer { buf, len })) => {
                let (off, size) = (num(2), num(3));
                let n = if size == 0 { len.saturating_sub(off) } else { size };
                if n == 0 || off.saturating_add(n) > *len {
                    return fail(9, format!("entry {i}: {off}+{size} of {len} bytes"));
                }
                Ok(Part::Buffer(buf.clone(), off, n))
            }
            _ => return fail(9, format!("entry {i}: it needs a live {type_name}")),
        };
        parts.push((slot.binding, slot.kind, part));
    }
    let dynamic = slots.iter().filter(|s| s.dynamic).count();
    let layout = layout.clone();
    let d = device(g);
    let made = scoped(&d, || {
        let parts = parts
            .into_iter()
            .map(|(binding, kind, part)| (binding, part.unwrap_or_else(|(id, tex)| Part::Texture(id, kind, view(&tex, kind)))))
            .collect();
        let parts = Box::new(Parts { layout, parts });
        (parts.group(&d), parts)
    });
    match made {
        Ok((group, parts)) => done(g.add(Obj::Group { group, dynamic, parts }, Owner::App), ""),
        Err(r) => r,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_shape_has_its_buffers_targets_and_groups_in_order() {
        let s = parse("vertex\tvs\nfragment\tfs\ntopology\tLines\ncull\tBack\ndepth\tLess\t1\nbuffer\t20\tPerInstance\t0:F32x3:0,1:U8x4Norm:12\nbuffer\t4\tPerVertex\t\ntarget\tScreen\tAlpha\ngroup\nslot\t0\tVertex\tUniform\t64\t1\nslot\t2\tFragment\tSampler\ngroup\nslot\t1\tBoth\tStorage\t16").unwrap();
        assert_eq!((s.vertex, s.fragment, s.topology, s.cull, s.depth), ("vs", "fs", "Lines", "Back", vec!["Less", "1"]));
        assert_eq!(s.buffers.iter().map(|b| (b.0, b.1, b.2.len())).collect::<Vec<_>>(), [(20, true, 2), (4, false, 0)]);
        assert_eq!(s.buffers[0].2[1].offset, 12);
        assert_eq!(s.targets, [("Screen", "Alpha")]);
        assert_eq!(s.groups.iter().map(|g| g.len()).collect::<Vec<_>>(), [2, 1]);
        assert!(s.groups[0][0].dynamic && s.groups[0][0].min_size == 64 && !s.groups[1][0].dynamic);
        assert!(parse("slot\t0\tVertex\tSampler").is_none());
        assert!(parse("buffer\t4\tPerVertex\t0:F64:0").is_none());
        assert!(parse("nope").is_none());
        let s = parse("samples\t4\nbias\t-2\t1.5\nbuffer\t8\tPerVertex\t0:U8x4:0,1:I16x2Norm:4\ngroup\ngroup\nslot\t0\tFragment\tTextureDepth\nslot\t1\tFragment\tCompareSampler\nslot\t2\tFragment\tTexture2dArray").unwrap();
        assert_eq!((s.samples, s.bias, s.buffers[0].2.len()), (4, (-2, 1.5), 2));
        assert_eq!(s.groups.iter().map(|g| g.len()).collect::<Vec<_>>(), [0, 3]);
        assert_eq!(parse("vertex\tvs").unwrap().samples, 1);
    }
}
