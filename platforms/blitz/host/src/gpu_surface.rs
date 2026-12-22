//! `<canvas data-gpu>` (docs/design/gpu-worker-design.md 6.6, 6.7; spike S2): a Blitz custom
//! widget that owns one `Rgba8Unorm` texture of the canvas's content box in device pixels and
//! paints it through Vello, which copies it into its atlas each frame. The picture is a
//! gradient until the GPU call kinds write the texture (M1). Without a GPU device (headless,
//! `vello_cpu` screenshots) the widget paints nothing.

use anyrender::{PaintScene, RenderContext, ResourceId, Scene};
use blitz_dom::node::ComputedStyles;
use blitz_dom::{DocumentMutator, LocalName, NodeData, NodeId, Widget};
use peniko::kurbo::{Affine, Rect};
use peniko::{Fill, ImageBrush, ImageSampler};
use wgpu_context::DeviceHandle;

/// The texture's usages of design 6.6, so that `Target` mode reuses the texture.
const USAGES: wgpu::TextureUsages = wgpu::TextureUsages::STORAGE_BINDING
    .union(wgpu::TextureUsages::RENDER_ATTACHMENT)
    .union(wgpu::TextureUsages::TEXTURE_BINDING)
    .union(wgpu::TextureUsages::COPY_SRC);

/// Red grows to the right, green downwards, blue is one half.
const GRADIENT: &str = r#"
@group(0) @binding(0) var out: texture_storage_2d<rgba8unorm, write>;

@compute @workgroup_size(8, 8)
fn main(@builtin(global_invocation_id) id: vec3<u32>) {
    let size = textureDimensions(out);
    if (id.x >= size.x || id.y >= size.y) { return; }
    let t = vec2<f32>(id.xy) / vec2<f32>(max(size - vec2<u32>(1u), vec2<u32>(1u)));
    textureStore(out, id.xy, vec4<f32>(t.x, t.y, 0.5, 1.0));
}
"#;

#[derive(Default)]
pub struct GpuSurfaceWidget {
    /// The registered texture and its size; None before the first paint and after a suspend.
    shown: Option<(ResourceId, u32, u32)>,
}

impl Widget for GpuSurfaceWidget {
    fn destroy_surfaces(&mut self) {
        // The window renderer unregisters its textures when it suspends.
        self.shown = None;
    }

    fn paint(&mut self, ctx: &mut dyn RenderContext, _styles: &ComputedStyles, width: u32, height: u32, _scale: f64) -> Scene {
        let mut scene = Scene::new();
        let Some(dev) = ctx.renderer_specific_context().and_then(|c| c.downcast::<DeviceHandle>().ok()) else { return scene };
        let max = dev.device.limits().max_texture_dimension_2d;
        let (w, h) = (width.clamp(1, max), height.clamp(1, max));
        if self.shown.is_none_or(|(_, sw, sh)| (sw, sh) != (w, h)) {
            if let Some((id, ..)) = self.shown.take() {
                ctx.unregister_resource(id);
            }
            match ctx.try_register_custom_resource(Box::new(gradient(&dev, w, h))) {
                Ok(id) => self.shown = Some((id, w, h)),
                Err(e) => eprintln!("[host] gpu surface: cannot register a {w}x{h} texture: {e:?}"),
            }
            if std::env::var_os("BOINK_LOG_TIMING").is_some() {
                eprintln!("[host] gpu surface: new {w}x{h} texture");
            }
        }
        if let Some((id, ..)) = self.shown {
            let brush = ImageBrush { image: id, sampler: ImageSampler::default() };
            scene.fill(Fill::NonZero, Affine::IDENTITY, anyrender::Paint::Resource(brush), None, &Rect::new(0.0, 0.0, w as f64, h as f64), Default::default());
        }
        scene
    }
}

/// A new surface texture holding the gradient.
fn gradient(dev: &DeviceHandle, width: u32, height: u32) -> wgpu::Texture {
    let d = &dev.device;
    let texture = d.create_texture(&wgpu::TextureDescriptor {
        label: Some("boink gpu surface"),
        size: wgpu::Extent3d { width, height, depth_or_array_layers: 1 },
        mip_level_count: 1,
        sample_count: 1,
        dimension: wgpu::TextureDimension::D2,
        format: wgpu::TextureFormat::Rgba8Unorm,
        usage: USAGES,
        view_formats: &[],
    });
    let module = d.create_shader_module(wgpu::ShaderModuleDescriptor { label: None, source: wgpu::ShaderSource::Wgsl(GRADIENT.into()) });
    let pipeline = d.create_compute_pipeline(&wgpu::ComputePipelineDescriptor {
        label: None,
        layout: None,
        module: &module,
        entry_point: Some("main"),
        compilation_options: Default::default(),
        cache: None,
    });
    let view = texture.create_view(&Default::default());
    let group = d.create_bind_group(&wgpu::BindGroupDescriptor {
        label: None,
        layout: &pipeline.get_bind_group_layout(0),
        entries: &[wgpu::BindGroupEntry { binding: 0, resource: wgpu::BindingResource::TextureView(&view) }],
    });
    let mut encoder = d.create_command_encoder(&Default::default());
    {
        let mut pass = encoder.begin_compute_pass(&Default::default());
        pass.set_pipeline(&pipeline);
        pass.set_bind_group(0, &group, &[]);
        pass.dispatch_workgroups(width.div_ceil(8), height.div_ceil(8), 1);
    }
    dev.queue.submit([encoder.finish()]);
    texture
}

/// Give `n` a surface widget when it is a `<canvas>` with `data-gpu`, take it away when the
/// attribute is gone.
pub fn sync(m: &mut DocumentMutator, n: NodeId) {
    let Some(NodeData::Element(el)) = m.doc.get_node(n).map(|x| &x.data) else { return };
    let want = &*el.name.local == "canvas" && el.attr(LocalName::from("data-gpu")).is_some();
    let has = el.custom_widget_data().is_some();
    if want && !has {
        m.set_custom_widget(n, Box::new(GpuSurfaceWidget::default()));
    } else if !want && has {
        m.remove_custom_widget(n);
    }
}

/// `sync` for `roots` and everything under them (a clone of a template with `data-gpu`).
pub fn sync_tree(m: &mut DocumentMutator, roots: &[NodeId]) {
    let mut stack = roots.to_vec();
    while let Some(n) = stack.pop() {
        if let Some(node) = m.doc.get_node(n) {
            stack.extend(node.children.iter().copied());
        }
        sync(m, n);
    }
}
