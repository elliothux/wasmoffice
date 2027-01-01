//! Full 26-opcode Vello CPU renderer with tight-BBox Alpha & Rec.601 Luminosity masks.

use std::sync::Arc;

use vello_common::color::AlphaColor;
use vello_common::fearless_simd::Level;
use vello_common::kurbo::{Affine, BezPath, Rect as KRect};
use vello_common::mask::Mask;
use vello_common::paint::{Image, ImageSource};
use vello_common::peniko::{Extend, Fill, ImageSampler};
use vello_common::pixmap::Pixmap;
use vello_cpu::{
    PixelFormat, RasterizerSettings, RenderContext, RenderMode, RenderSettings, Resources,
    TargetInit,
};

use crate::asset_store::{AssetStore, RenderMetrics, SceneView};
use crate::cpu_ops::*;
use crate::error::RasterError;
use crate::player_dirty::node_effective_dirty_rect_with_style;
use crate::wosc::*;

#[derive(Clone)]
struct SavedExecState {
    transform: Mat2D,
    style: StyleSpec,
    pixel_centers: bool,
    integer_screen_glyphs: bool,
    clip_bounds: Option<Rect>,
    clip_count: u8,
    layer_pushed: bool,
    is_mask_frame: bool,
}

struct MaskTarget {
    ctx: RenderContext,
    origin_x: u16,
    origin_y: u16,
    width: u16,
    height: u16,
    blend: BlendMode,
    mask_bytes: u64,
    group_bytes: u64,
}

enum ActiveMask {
    Live(Box<MaskTarget>),
    Empty,
}

pub(crate) struct ExecEnv<'a> {
    root_ctx: RenderContext,
    root_origin: (f64, f64),
    pub(crate) target_rect: Rect,
    mask_stack: Vec<ActiveMask>,
    resources: Resources,
    settings: RenderSettings,
    pub(crate) transform: Mat2D,
    pub(crate) style: StyleSpec,
    pub(crate) pixel_centers: bool,
    pub(crate) integer_screen_glyphs: bool,
    pub(crate) clip_bounds: Option<Rect>,
    stack: Vec<SavedExecState>,
    current_mask_bytes: u64,
    current_group_bytes: u64,
    pub(crate) metrics: RenderMetrics,
    pub(crate) assets: &'a mut AssetStore,
    fault_region: Option<u64>,
}

impl<'a> ExecEnv<'a> {
    pub(crate) fn active_ctx_and_origin(&mut self) -> Option<(&mut RenderContext, (f64, f64))> {
        if let Some(m) = self.mask_stack.last_mut() {
            return match m {
                ActiveMask::Empty => None,
                ActiveMask::Live(t) => {
                    Some((&mut t.ctx, (f64::from(t.origin_x), f64::from(t.origin_y))))
                }
            };
        }
        Some((&mut self.root_ctx, self.root_origin))
    }

    pub(crate) fn apply_canvas_transform(&mut self, canvas_tf: Mat2D) {
        if let Some((ctx, (ox, oy))) = self.active_ctx_and_origin() {
            let local = Mat2D::translate(-ox, -oy).multiply(canvas_tf);
            ctx.set_transform(to_affine(local));
        }
    }

    fn record_alloc_peaks(&mut self, base_staging: u64, transient_mask: u64) {
        let mask_total = self.current_mask_bytes + transient_mask;
        self.metrics.peak_mask_bytes = self.metrics.peak_mask_bytes.max(mask_total);
        let staging_total = base_staging + self.current_group_bytes + transient_mask;
        self.metrics.peak_staging_bytes = self.metrics.peak_staging_bytes.max(staging_total);
        self.metrics.peak_alloc_bytes = self
            .metrics
            .peak_alloc_bytes
            .max(base_staging + self.current_group_bytes + mask_total);
    }

    fn push_clip_spec(&mut self, clip: &ClipSpec) -> u8 {
        match clip {
            ClipSpec::Rect(r) => {
                let dev_bbox = transform_rect_bbox(self.transform, *r);
                self.clip_bounds = Some(match self.clip_bounds {
                    Some(prev) => prev.intersect(dev_bbox).unwrap_or(Rect::new(0.0, 0.0, 0.0, 0.0)),
                    None => dev_bbox,
                });
                let tf = self.transform;
                self.apply_canvas_transform(tf);
                if let Some((ctx, _)) = self.active_ctx_and_origin() {
                    ctx.set_fill_rule(Fill::NonZero);
                    ctx.push_clip_rect(&to_krect(*r));
                    return 1;
                }
                0
            }
            ClipSpec::Path { even_odd, segs } => {
                let bp = segs_to_bezpath(segs);
                let tf = self.transform;
                self.apply_canvas_transform(tf);
                if let Some((ctx, _)) = self.active_ctx_and_origin() {
                    ctx.set_fill_rule(if *even_odd {
                        Fill::EvenOdd
                    } else {
                        Fill::NonZero
                    });
                    ctx.push_clip_path(&bp);
                    return 1;
                }
                0
            }
            ClipSpec::GradientHalfPlane {
                x0,
                y0,
                x1,
                y1,
                keep_positive,
            } => {
                let clip_area = self.clip_bounds.unwrap_or(self.target_rect);
                if let Some(poly) = build_single_halfplane_poly(
                    self.transform,
                    *x0,
                    *y0,
                    *x1,
                    *y1,
                    *keep_positive,
                    clip_area,
                ) && let Some((ctx, (ox, oy))) = self.active_ctx_and_origin()
                {
                    ctx.set_transform(to_affine(Mat2D::translate(-ox, -oy)));
                    ctx.set_fill_rule(Fill::NonZero);
                    ctx.push_clip_path(&poly);
                    self.apply_canvas_transform(self.transform);
                    return 1;
                }
                0
            }
        }
    }

    fn save_state(&mut self, clip_count: u8, layer_pushed: bool, is_mask_frame: bool) {
        self.stack.push(SavedExecState {
            transform: self.transform,
            style: self.style,
            pixel_centers: self.pixel_centers,
            integer_screen_glyphs: self.integer_screen_glyphs,
            clip_bounds: self.clip_bounds,
            clip_count,
            layer_pushed,
            is_mask_frame,
        });
    }

    fn restore_state(&mut self) -> Result<(), RasterError> {
        let prev = self
            .stack
            .pop()
            .ok_or_else(|| RasterError::StateError("unbalanced Restore".into()))?;
        if prev.is_mask_frame {
            let mask = self
                .mask_stack
                .pop()
                .ok_or_else(|| RasterError::StateError("missing active mask frame".into()))?;
            if let ActiveMask::Live(mut target) = mask {
                target.ctx.pop_layer();
                target.ctx.flush();
                let mut grp_pm = Pixmap::new(target.width, target.height);
                target.ctx.render_with(
                    &mut grp_pm,
                    &mut self.resources,
                    RasterizerSettings {
                        render_mode: RenderMode::OptimizeSpeed,
                        target_init: TargetInit::Clear(AlphaColor::TRANSPARENT),
                        pixel_format: PixelFormat::Rgba8,
                        offset: (0, 0),
                    },
                );
                self.current_mask_bytes = self.current_mask_bytes.saturating_sub(target.mask_bytes);
                self.current_group_bytes =
                    self.current_group_bytes.saturating_sub(target.group_bytes);
                let bx = f64::from(target.origin_x);
                let by = f64::from(target.origin_y);
                let bw = f64::from(target.width);
                let bh = f64::from(target.height);
                if let Some((parent_ctx, (pox, poy))) = self.active_ctx_and_origin() {
                    let lx = bx - pox;
                    let ly = by - poy;
                    parent_ctx.set_transform(Affine::IDENTITY);
                    parent_ctx.set_blend_mode(to_blend(target.blend));
                    parent_ctx.set_paint(Image {
                        image: ImageSource::Pixmap(Arc::new(grp_pm)),
                        sampler: ImageSampler {
                            x_extend: Extend::Pad,
                            y_extend: Extend::Pad,
                            quality: vello_common::peniko::ImageQuality::Low,
                            alpha: 1.0,
                        },
                    });
                    parent_ctx.set_paint_transform(Affine::translate((lx, ly)));
                    parent_ctx.fill_rect(&KRect::new(lx, ly, lx + bw, ly + bh));
                    parent_ctx.reset_paint_transform();
                }
            }
        } else if let Some((ctx, _)) = self.active_ctx_and_origin() {
            for _ in 0..prev.clip_count {
                ctx.pop_clip();
            }
            if prev.layer_pushed {
                ctx.pop_layer();
            }
        }
        self.transform = prev.transform;
        self.style = prev.style;
        self.pixel_centers = prev.pixel_centers;
        self.integer_screen_glyphs = prev.integer_screen_glyphs;
        self.clip_bounds = prev.clip_bounds;
        self.apply_canvas_transform(self.transform);
        Ok(())
    }

    fn execute_mask_push(
        &mut self,
        mask_kind: MaskKind,
        mask_bounds: Rect,
        prims: &[MaskPrim],
        base_staging: u64,
    ) -> Result<(), RasterError> {
        let dev_bounds = transform_rect_bbox(self.transform, mask_bounds);
        let eff_clip = match self.clip_bounds {
            Some(c) => match c.intersect(self.target_rect) {
                Some(r) => r,
                None => {
                    self.mask_stack.push(ActiveMask::Empty);
                    self.save_state(0, false, true);
                    return Ok(());
                }
            },
            None => self.target_rect,
        };
        let Some([bx, by, bw, bh]) = clamp_pixel_bbox(dev_bounds, eff_clip) else {
            self.mask_stack.push(ActiveMask::Empty);
            self.save_state(0, false, true);
            return Ok(());
        };
        if self.mask_stack.iter().any(|m| matches!(m, ActiveMask::Empty)) {
            self.mask_stack.push(ActiveMask::Empty);
            self.save_state(0, false, true);
            return Ok(());
        }

        let px_count = u64::from(bw) * u64::from(bh);
        let mask_rgba_bytes = px_count * 4;
        let mask_alpha_bytes = px_count;
        let group_bytes = px_count * 4;
        self.record_alloc_peaks(base_staging, mask_rgba_bytes + mask_alpha_bytes + group_bytes);

        self.metrics.mask_count += 1;
        match mask_kind {
            MaskKind::Alpha => self.metrics.alpha_mask_count += 1,
            MaskKind::Luminosity => self.metrics.luma_mask_count += 1,
        }

        let mut mask_ctx = RenderContext::new_with(bw, bh, self.settings);
        let local_tf = Mat2D::translate(-f64::from(bx), -f64::from(by)).multiply(self.transform);
        mask_ctx.set_transform(to_affine(local_tf));
        for prim in prims {
            match prim {
                MaskPrim::Rect { rect, color } => {
                    mask_ctx.set_paint(to_alpha_color(*color, 1.0));
                    mask_ctx.fill_rect(&to_krect(*rect));
                }
                MaskPrim::Radial {
                    cx0,
                    cy0,
                    r0,
                    cx1,
                    cy1,
                    r1,
                    stops,
                } => {
                    let grad = build_radial_gradient(*cx0, *cy0, *r0, *cx1, *cy1, *r1, stops, 1.0);
                    mask_ctx.set_paint(grad);
                    mask_ctx.fill_rect(&KRect::new(
                        mask_bounds.x,
                        mask_bounds.y,
                        mask_bounds.right(),
                        mask_bounds.bottom(),
                    ));
                }
                MaskPrim::Path {
                    even_odd,
                    color,
                    segs,
                } => {
                    mask_ctx.set_fill_rule(if *even_odd {
                        Fill::EvenOdd
                    } else {
                        Fill::NonZero
                    });
                    mask_ctx.set_paint(to_alpha_color(*color, 1.0));
                    mask_ctx.fill_path(&segs_to_bezpath(segs));
                }
            }
        }
        mask_ctx.flush();
        let mut mask_pm = Pixmap::new(bw, bh);
        mask_ctx.render_with(
            &mut mask_pm,
            &mut self.resources,
            RasterizerSettings {
                render_mode: RenderMode::OptimizeSpeed,
                target_init: TargetInit::Clear(AlphaColor::TRANSPARENT),
                pixel_format: PixelFormat::Rgba8,
                offset: (0, 0),
            },
        );
        let alpha = compute_mask_alpha(
            mask_pm.data_as_u8_slice(),
            matches!(mask_kind, MaskKind::Luminosity),
        );
        let vello_mask = Mask::from_parts(alpha, bw, bh);

        let mut grp_ctx = RenderContext::new_with(bw, bh, self.settings);
        grp_ctx.set_transform(to_affine(local_tf));
        grp_ctx.push_layer(None, None, Some(1.0), Some(vello_mask), None);

        self.current_mask_bytes += mask_alpha_bytes;
        self.current_group_bytes += group_bytes;
        self.mask_stack.push(ActiveMask::Live(Box::new(MaskTarget {
            ctx: grp_ctx,
            origin_x: bx,
            origin_y: by,
            width: bw,
            height: bh,
            blend: self.style.blend_mode,
            mask_bytes: mask_alpha_bytes,
            group_bytes,
        })));
        self.save_state(0, true, true);
        Ok(())
    }

}


/// Render a retained scene region `[origin_x, origin_y, width, height]` into straight RGBA8.
#[allow(clippy::too_many_arguments)]
pub fn render_region_cpu(
    scene: &SceneView<'_>,
    assets: &mut AssetStore,
    origin_x: u16,
    origin_y: u16,
    width: u16,
    height: u16,
    clear_color: AlphaColor<vello_common::color::Srgb>,
    fault_region: Option<u64>,
) -> Result<(Vec<u8>, RenderMetrics), RasterError> {
    let settings = RenderSettings {
        level: Level::try_detect().unwrap_or(Level::baseline()),
        num_threads: 0,
    };
    let base_staging = u64::from(width) * u64::from(height) * 4;
    let mut env = ExecEnv {
        // Render in global canvas coordinates and crop via `RasterizerSettings::offset` so
        // tiled redraws match untiled cold renders bit-for-bit without f32 translation drift.
        root_ctx: RenderContext::new_with(
            origin_x.saturating_add(width),
            origin_y.saturating_add(height),
            settings,
        ),
        root_origin: (0.0, 0.0),
        target_rect: Rect::new(
            f64::from(origin_x),
            f64::from(origin_y),
            f64::from(width),
            f64::from(height),
        ),
        mask_stack: Vec::new(),
        resources: Resources::new(),
        settings,
        transform: Mat2D::identity(),
        style: StyleSpec::default(),
        pixel_centers: false,
        integer_screen_glyphs: false,
        clip_bounds: None,
        stack: Vec::new(),
        current_mask_bytes: 0,
        current_group_bytes: 0,
        metrics: RenderMetrics::default(),
        assets,
        fault_region,
    };
    env.record_alloc_peaks(base_staging, 0);
    env.apply_canvas_transform(Mat2D::identity());

    for &node in scene.nodes {
        env.metrics.visited_nodes = env.metrics.visited_nodes.saturating_add(1);
        if let Some(bad_region) = env.fault_region
            && node.region_id == bad_region
        {
            return Err(RasterError::InjectedFault(format!(
                "draw fault on region_id={bad_region} node_id={}",
                node.id
            )));
        }

        let opcode = node.op.opcode() as usize;
        if opcode < env.metrics.op_draw_counts.len() {
            env.metrics.op_draw_counts[opcode] += 1;
        }

        if node.op.is_state_op() {
            match &node.op {
                DrawOp::Transform(m) => {
                    env.save_state(0, false, false);
                    env.transform = env.transform.multiply(*m);
                    env.apply_canvas_transform(env.transform);
                }
                DrawOp::ClipRect(r) => {
                    env.save_state(0, false, false);
                    let pushed = env.push_clip_spec(&ClipSpec::Rect(*r));
                    if let Some(top) = env.stack.last_mut() {
                        top.clip_count = pushed;
                    }
                }
                DrawOp::ClipPath { even_odd, segs } => {
                    env.save_state(0, false, false);
                    let pushed = env.push_clip_spec(&ClipSpec::Path {
                        even_odd: *even_odd,
                        segs: segs.clone(),
                    });
                    if let Some(top) = env.stack.last_mut() {
                        top.clip_count = pushed;
                    }
                }
                DrawOp::Style {
                    fill_alpha,
                    stroke_alpha,
                    blend_mode,
                } => {
                    env.style.fill_alpha = *fill_alpha;
                    env.style.stroke_alpha = *stroke_alpha;
                    env.style.blend_mode = *blend_mode;
                }
                DrawOp::PixelCenters(on) => env.pixel_centers = *on,
                DrawOp::IntegerScreenGlyphs(on) => env.integer_screen_glyphs = *on,
                DrawOp::Layer {
                    opacity,
                    blend_mode,
                    clip_bounds,
                } => {
                    env.save_state(0, false, false);
                    let clip_path = if !clip_bounds.is_empty() {
                        let mut bp = BezPath::new();
                        let kr = to_krect(*clip_bounds);
                        bp.move_to((kr.x0, kr.y0));
                        bp.line_to((kr.x1, kr.y0));
                        bp.line_to((kr.x1, kr.y1));
                        bp.line_to((kr.x0, kr.y1));
                        bp.close_path();
                        Some(bp)
                    } else {
                        None
                    };
                    if let Some((ctx, _)) = env.active_ctx_and_origin() {
                        ctx.push_layer(
                            clip_path.as_ref(),
                            Some(to_blend(*blend_mode)),
                            Some(opacity.clamp(0.0, 1.0)),
                            None,
                            None,
                        );
                        if let Some(top) = env.stack.last_mut() {
                            top.layer_pushed = true;
                        }
                    }
                    if !clip_bounds.is_empty() {
                        let dev = transform_rect_bbox(env.transform, *clip_bounds);
                        env.clip_bounds = Some(match env.clip_bounds {
                            Some(p) => p.intersect(dev).unwrap_or(Rect::new(0.0, 0.0, 0.0, 0.0)),
                            None => dev,
                        });
                    }
                }
                DrawOp::Mask {
                    mask_kind,
                    mask_bounds,
                    prims,
                } => {
                    env.execute_mask_push(*mask_kind, *mask_bounds, prims, base_staging)?;
                }
                DrawOp::Restore => {
                    env.restore_state()?;
                }
                _ => {}
            }
            continue;
        }

        // Leaf draw node: skip if inside an empty off-tile mask or disjoint from target tile.
        if env.mask_stack.iter().any(|m| matches!(m, ActiveMask::Empty)) {
            continue;
        }
        let saved_tf = env.transform;
        let saved_style = env.style;
        let saved_clip = env.clip_bounds;

        if let Some(sp) = scene.spatials.get(&node.spatial_id) {
            env.transform = env.transform.multiply(*sp);
        }
        if let Some(st) = scene.styles.get(&node.style_id) {
            env.style = *st;
        }
        let dirty = node_effective_dirty_rect_with_style(node, env.transform, &env.style);
        if !dirty.is_empty() && !dirty.intersects(env.target_rect) {
            env.transform = saved_tf;
            env.style = saved_style;
            env.clip_bounds = saved_clip;
            continue;
        }

        let pushed_clip = if let Some(clip) = scene.clips.get(&node.clip_id) {
            env.push_clip_spec(clip)
        } else {
            0
        };
        env.apply_canvas_transform(env.transform);

        let draw_res = env.draw_leaf_op(&node.op);

        if pushed_clip > 0
            && let Some((ctx, _)) = env.active_ctx_and_origin()
        {
            for _ in 0..pushed_clip {
                ctx.pop_clip();
            }
        }
        env.transform = saved_tf;
        env.style = saved_style;
        env.clip_bounds = saved_clip;
        env.apply_canvas_transform(env.transform);
        draw_res?;
    }

    while !env.stack.is_empty() {
        env.restore_state()?;
    }
    env.root_ctx.flush();
    let mut target = Pixmap::new(width, height);
    env.root_ctx.render_with(
        &mut target,
        &mut env.resources,
        RasterizerSettings {
            render_mode: RenderMode::OptimizeSpeed,
            target_init: TargetInit::Clear(clear_color),
            pixel_format: PixelFormat::Rgba8,
            offset: (-i32::from(origin_x), -i32::from(origin_y)),
        },
    );
    let rgba = unpremultiply_rgba(target.data_as_u8_slice());
    Ok((rgba, env.metrics))
}
