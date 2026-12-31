//! `<canvas data-gpu>` (docs/design/gpu-worker-design.md 6.6, 6.7): a Blitz custom widget that
//! paints the texture of the GPU surface of its name (`gpu_compute.rs`, kinds 128 to 130),
//! scaled to its box. Vello copies the texture into its atlas each frame, so a write of the
//! app shows at the next redraw. The widget keeps only the registered texture; the surface
//! (name, texture, size, waiters) is in the host's registry (`gpu_compute::paint`). Without a
//! surface, or with no GPU device in paint (headless, `vello_cpu` screenshots), it paints nothing. Only the picture of
//! `boink ask` (devimpl.rs) has the surface too.

use anyrender::{PaintScene, RenderContext, ResourceId, Scene};
use blitz_dom::node::ComputedStyles;
use blitz_dom::{DocumentMutator, LocalName, NodeData, NodeId, Widget};
use peniko::kurbo::{Affine, Rect};
use peniko::{Fill, ImageBrush, ImageSampler};
use wgpu_context::DeviceHandle;

#[derive(Default)]
pub struct GpuSurfaceWidget {
    /// The `data-gpu` name (Blitz replays the attributes when the widget is set).
    name: String,
    /// The registered texture and the surface's texture number; None before the first paint
    /// and after a suspend.
    shown: Option<(ResourceId, u64)>,
}

impl Widget for GpuSurfaceWidget {
    fn attribute_changed(&mut self, name: &str, _old: Option<&str>, new: Option<&str>) {
        if name == "data-gpu" {
            self.name = new.unwrap_or("").to_string();
        }
    }

    fn destroy_surfaces(&mut self) {
        // The window renderer unregisters its textures when it suspends.
        self.shown = None;
    }

    fn paint(&mut self, ctx: &mut dyn RenderContext, _styles: &ComputedStyles, width: u32, height: u32, _scale: f64) -> Scene {
        let mut scene = Scene::new();
        let Some(dev) = ctx.renderer_specific_context().and_then(|c| c.downcast::<DeviceHandle>().ok()) else {
            // The picture of `boink ask`, which the CPU paints.
            if let Some(image) = crate::dev::surface_image(&self.name) {
                let fit = Affine::scale_non_uniform(width as f64 / f64::from(image.width), height as f64 / f64::from(image.height));
                let brush = ImageBrush { image: &image, sampler: ImageSampler::default() };
                scene.fill(Fill::NonZero, Affine::IDENTITY, anyrender::Paint::Image(brush), Some(fit), &Rect::new(0.0, 0.0, width as f64, height as f64), Default::default());
            }
            return scene;
        };
        let Some((tex, generation, tw, th)) = crate::gpu_compute::paint(&self.name, &dev, width, height) else {
            if let Some((id, _)) = self.shown.take() {
                ctx.unregister_resource(id);
            }
            return scene;
        };
        if self.shown.is_none_or(|(_, g)| g != generation) {
            if let Some((id, _)) = self.shown.take() {
                ctx.unregister_resource(id);
            }
            match ctx.try_register_custom_resource(Box::new(tex)) {
                Ok(id) => self.shown = Some((id, generation)),
                Err(e) => eprintln!("[host] gpu surface: cannot register a {tw}x{th} texture: {e:?}"),
            }
        }
        if let Some((id, _)) = self.shown {
            let brush = ImageBrush { image: id, sampler: ImageSampler::default() };
            // The texture fills the box; until the app answers a resize, the old picture is scaled.
            let fit = Affine::scale_non_uniform(width as f64 / tw as f64, height as f64 / th as f64);
            scene.fill(Fill::NonZero, Affine::IDENTITY, anyrender::Paint::Resource(brush), Some(fit), &Rect::new(0.0, 0.0, width as f64, height as f64), Default::default());
        }
        scene
    }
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
