//! 26-opcode WOSC v2 recording onto `vello_gpu::Scene` for `WebGl2Backend`.

use std::collections::BTreeMap;

use vello_common::TextureId;
use vello_common::color::AlphaColor;
use vello_common::fearless_simd::Level;
use vello_common::kurbo::{Affine, BezPath, Rect as KRect};
use vello_common::paint::{Image, ImageSource, TextureRegion};
use vello_common::peniko::{
    BlendMode as PenikoBlendMode, Compose, Extend, Fill, ImageQuality, ImageSampler, Mix,
};
use vello_gpu::{Scene, WebGlRenderOptions, WebGlRenderTarget};

use crate::asset_store::{AssetStore, RenderMetrics};
use crate::cpu_ops::*;
use crate::error::RasterError;
use crate::glyph_cache::{snap_glyph_xy, subpixel_phase_x};
use crate::gpu::WebGl2Backend;
use crate::wosc::*;

#[derive(Clone)]
struct SavedGpuState {
    transform: Mat2D,
    style: StyleSpec,
    pixel_centers: bool,
    integer_screen_glyphs: bool,
    clip_bounds: Option<Rect>,
    clip_count: u8,
    layer_pushed: bool,
    mask_frame: Option<ActiveMaskFrame>,
}

#[derive(Clone, Copy)]
struct ActiveMaskFrame {
    bx: u16,
    by: u16,
    bw: u16,
    bh: u16,
    texture_id: Option<TextureId>,
    mask_bytes: u64,
}

impl WebGl2Backend {
    /// Stage all 26 WOSC v2 opcodes into `staging_tex` + `overlay_staging_tex` without committing.
    #[allow(clippy::too_many_arguments)]
    pub fn stage_content(
        &mut self,
        spatials: &BTreeMap<u32, Mat2D>,
        clips: &BTreeMap<u32, ClipSpec>,
        styles: &BTreeMap<u32, StyleSpec>,
        sorted_nodes: &[&DrawNode],
        overlays: &[OverlayItem],
        assets: &mut AssetStore,
        clear_color: AlphaColor<vello_common::color::Srgb>,
        fault_region: Option<u64>,
        fail_on_alloc: bool,
        fail_on_commit: bool,
    ) -> Result<RenderMetrics, RasterError> {
        self.pending_kind = None;
        if self.destroyed {
            return Err(RasterError::StateError("webgl backend disposed".into()));
        }
        if fail_on_alloc {
            return Err(RasterError::InjectedFault("staging allocation fault".into()));
        }
        self.drain_gl_errors();
        self.sync_assets(assets).map_err(RasterError::StateError)?;

        let w = self.width;
        let h = self.height;
        let target_rect = Rect::new(0.0, 0.0, f64::from(w), f64::from(h));
        let base_staging = u64::from(w) * u64::from(h) * 4;
        let mut metrics = RenderMetrics {
            peak_staging_bytes: base_staging,
            peak_alloc_bytes: base_staging,
            ..RenderMetrics::default()
        };

        let mut scene = Scene::new_with(w, h, Level::try_detect().unwrap_or(Level::baseline()));
        let mut transform = Mat2D::identity();
        let mut style = StyleSpec::default();
        let mut pixel_centers = false;
        let mut integer_screen_glyphs = false;
        let mut clip_bounds: Option<Rect> = None;
        let mut stack: Vec<SavedGpuState> = Vec::new();
        let mut mask_cursor = 0usize;
        let mut current_mask_bytes = 0u64;
        let mut empty_mask_depth = 0u32;

        scene.set_transform(Affine::IDENTITY);

        for &node in sorted_nodes {
            metrics.visited_nodes = metrics.visited_nodes.saturating_add(1);
            if let Some(bad) = fault_region
                && node.region_id == bad
            {
                return Err(RasterError::InjectedFault(format!(
                    "draw fault on region_id={bad} node_id={}",
                    node.id
                )));
            }
            let op_idx = node.op.opcode() as usize;
            if op_idx < metrics.op_draw_counts.len() {
                metrics.op_draw_counts[op_idx] += 1;
            }

            if node.op.is_state_op() {
                match &node.op {
                    DrawOp::Transform(m) => {
                        stack.push(SavedGpuState {
                            transform, style, pixel_centers, integer_screen_glyphs,
                            clip_bounds, clip_count: 0, layer_pushed: false, mask_frame: None,
                        });
                        transform = transform.multiply(*m);
                        scene.set_transform(to_affine(transform));
                    }
                    DrawOp::ClipRect(r) => {
                        let dev = transform_rect_bbox(transform, *r);
                        stack.push(SavedGpuState {
                            transform, style, pixel_centers, integer_screen_glyphs,
                            clip_bounds, clip_count: u8::from(empty_mask_depth == 0),
                            layer_pushed: false, mask_frame: None,
                        });
                        clip_bounds = Some(match clip_bounds {
                            Some(p) => p.intersect(dev).unwrap_or(Rect::new(0.0, 0.0, 0.0, 0.0)),
                            None => dev,
                        });
                        if empty_mask_depth == 0 {
                            scene.set_fill_rule(Fill::NonZero);
                            scene.push_clip_rect(&to_krect(*r));
                        }
                    }
                    DrawOp::ClipPath { even_odd, segs } => {
                        stack.push(SavedGpuState {
                            transform, style, pixel_centers, integer_screen_glyphs,
                            clip_bounds, clip_count: u8::from(empty_mask_depth == 0),
                            layer_pushed: false, mask_frame: None,
                        });
                        if empty_mask_depth == 0 {
                            scene.set_fill_rule(if *even_odd { Fill::EvenOdd } else { Fill::NonZero });
                            scene.push_clip_path(&segs_to_bezpath(segs));
                        }
                    }
                    DrawOp::Style { fill_alpha, stroke_alpha, blend_mode } => {
                        style.fill_alpha = *fill_alpha;
                        style.stroke_alpha = *stroke_alpha;
                        style.blend_mode = *blend_mode;
                    }
                    DrawOp::PixelCenters(on) => pixel_centers = *on,
                    DrawOp::IntegerScreenGlyphs(on) => integer_screen_glyphs = *on,
                    DrawOp::Layer { opacity, blend_mode, clip_bounds: lb } => {
                        stack.push(SavedGpuState {
                            transform, style, pixel_centers, integer_screen_glyphs,
                            clip_bounds, clip_count: 0, layer_pushed: empty_mask_depth == 0,
                            mask_frame: None,
                        });
                        if empty_mask_depth == 0 {
                            let clip_bp = (!lb.is_empty()).then(|| rect_bezpath(*lb));
                            scene.push_layer(
                                clip_bp.as_ref(),
                                Some(to_blend(*blend_mode)),
                                Some(opacity.clamp(0.0, 1.0)),
                                None,
                                None,
                            );
                        }
                        if !lb.is_empty() {
                            let dev = transform_rect_bbox(transform, *lb);
                            clip_bounds = Some(match clip_bounds {
                                Some(p) => p.intersect(dev).unwrap_or(Rect::new(0.0, 0.0, 0.0, 0.0)),
                                None => dev,
                            });
                        }
                    }
                    DrawOp::Mask { mask_kind, mask_bounds, prims } => {
                        let dev = transform_rect_bbox(transform, *mask_bounds);
                        let eff = clip_bounds.map_or(Some(target_rect), |c| c.intersect(target_rect));
                        let Some(bbox) = eff.and_then(|c| clamp_pixel_bbox(dev, c)).filter(|_| empty_mask_depth == 0) else {
                            empty_mask_depth += 1;
                            stack.push(SavedGpuState {
                                transform, style, pixel_centers, integer_screen_glyphs,
                                clip_bounds, clip_count: 0, layer_pushed: false,
                                mask_frame: Some(ActiveMaskFrame { bx: 0, by: 0, bw: 0, bh: 0, texture_id: None, mask_bytes: 0 }),
                            });
                            continue;
                        };
                        let [bx, by, bw, bh] = bbox;
                        let mask_bytes = u64::from(bw) * u64::from(bh) * 4 * 2;
                        current_mask_bytes += mask_bytes;
                        metrics.peak_mask_bytes = metrics.peak_mask_bytes.max(current_mask_bytes);
                        metrics.peak_alloc_bytes = metrics.peak_alloc_bytes.max(base_staging + current_mask_bytes);
                        metrics.peak_staging_bytes = metrics.peak_staging_bytes.max(base_staging + current_mask_bytes);
                        metrics.mask_count += 1;
                        match mask_kind {
                            MaskKind::Alpha => metrics.alpha_mask_count += 1,
                            MaskKind::Luminosity => metrics.luma_mask_count += 1,
                        }
                        let tid = self.render_mask_texture(mask_cursor, *mask_kind, *mask_bounds, prims, transform, bbox)?;
                        mask_cursor += 1;
                        let clip_bp = rect_bezpath(Rect::new(f64::from(bx), f64::from(by), f64::from(bw), f64::from(bh)));
                        scene.set_transform(Affine::IDENTITY);
                        scene.push_layer(Some(&clip_bp), Some(to_blend(style.blend_mode)), Some(1.0), None, None);
                        scene.set_transform(to_affine(transform));
                        stack.push(SavedGpuState {
                            transform, style, pixel_centers, integer_screen_glyphs,
                            clip_bounds, clip_count: 0, layer_pushed: true,
                            mask_frame: Some(ActiveMaskFrame { bx, by, bw, bh, texture_id: Some(tid), mask_bytes }),
                        });
                    }
                    DrawOp::Restore => {
                        let prev = stack.pop().ok_or_else(|| RasterError::StateError("unbalanced Restore".into()))?;
                        restore_gpu_state(
                            &mut scene, prev, &mut transform, &mut style, &mut pixel_centers,
                            &mut integer_screen_glyphs, &mut clip_bounds, &mut current_mask_bytes,
                            &mut empty_mask_depth,
                        );
                    }
                    _ => {}
                }
                continue;
            }

            if empty_mask_depth > 0 {
                continue;
            }

            let saved_tf = transform;
            let saved_style = style;
            let saved_clip = clip_bounds;
            if let Some(sp) = spatials.get(&node.spatial_id) {
                transform = transform.multiply(*sp);
            }
            if let Some(st) = styles.get(&node.style_id) {
                style = *st;
            }
            let pushed_clip = clips.get(&node.clip_id).map_or(0, |clip| {
                push_gpu_clip(&mut scene, clip, transform, &mut clip_bounds, target_rect)
            });
            scene.set_transform(to_affine(transform));

            let draw_res = self.draw_leaf_op(
                &mut scene, assets, &node.op, transform, style,
                pixel_centers, integer_screen_glyphs, clip_bounds.unwrap_or(target_rect), &mut metrics,
            );
            for _ in 0..pushed_clip {
                scene.pop_clip();
            }
            transform = saved_tf;
            style = saved_style;
            clip_bounds = saved_clip;
            scene.set_transform(to_affine(transform));
            draw_res?;
        }

        while let Some(prev) = stack.pop() {
            restore_gpu_state(
                &mut scene, prev, &mut transform, &mut style, &mut pixel_centers,
                &mut integer_screen_glyphs, &mut clip_bounds, &mut current_mask_bytes,
                &mut empty_mask_depth,
            );
        }

        let staging = self.staging_tex.clone().ok_or_else(|| RasterError::StateError("missing staging texture".into()))?;
        let depth = self.render_depth.as_ref().ok_or_else(|| RasterError::StateError("missing render depth".into()))?;
        let renderer = self.renderer.as_mut().ok_or_else(|| RasterError::StateError("webgl renderer disposed".into()))?;
        let resources = self.resources.as_mut().ok_or_else(|| RasterError::StateError("webgl resources disposed".into()))?;
        let target = renderer
            .create_texture_target(&staging, Some(depth), w, h)
            .map_err(|e| RasterError::StateError(format!("staging target: {e:?}")))?;
        let mut opts = WebGlRenderOptions::default();
        opts.clear_color = clear_color;
        opts.flip_y = false;
        renderer
            .render(
                &scene,
                resources,
                WebGlRenderTarget::Texture(&target),
                &self.bindings,
                opts,
            )
            .map_err(|e| RasterError::StateError(format!("WebGlRenderer::render: {e:?}")))?;

        // G06 atomic staging: compose overlays into overlay_staging_tex without swapping or blitting default FB.
        let ov_staging = self
            .overlay_staging_tex
            .clone()
            .ok_or_else(|| RasterError::StateError("missing overlay staging texture".into()))?;
        self.blit_texture_to_target(&staging, Some(&ov_staging), false)?;
        self.draw_overlays_into(&ov_staging, overlays)?;
        self.check_gl_error("stage_content")?;
        if fail_on_commit {
            return Err(RasterError::InjectedFault("atomic commit fault".into()));
        }
        self.pending_kind = Some(crate::gpu::PendingGpuKind::Content);
        Ok(metrics)
    }

    /// Render all 26 WOSC v2 opcodes, publish to default framebuffer, and commit textures.
    #[allow(clippy::too_many_arguments)]
    pub fn render_and_commit(
        &mut self,
        spatials: &BTreeMap<u32, Mat2D>,
        clips: &BTreeMap<u32, ClipSpec>,
        styles: &BTreeMap<u32, StyleSpec>,
        sorted_nodes: &[&DrawNode],
        overlays: &[OverlayItem],
        assets: &mut AssetStore,
        clear_color: AlphaColor<vello_common::color::Srgb>,
        fault_region: Option<u64>,
        fail_on_alloc: bool,
        fail_on_commit: bool,
    ) -> Result<RenderMetrics, RasterError> {
        let metrics = self.stage_content(
            spatials,
            clips,
            styles,
            sorted_nodes,
            overlays,
            assets,
            clear_color,
            fault_region,
            fail_on_alloc,
            fail_on_commit,
        )?;
        self.publish_staged(false)?;
        self.commit_staged()?;
        Ok(metrics)
    }

    #[allow(clippy::too_many_arguments)]
    fn draw_leaf_op(
        &mut self,
        scene: &mut Scene,
        assets: &mut AssetStore,
        op: &DrawOp,
        canvas_tf: Mat2D,
        style: StyleSpec,
        pixel_centers: bool,
        global_int_glyphs: bool,
        clip_area: Rect,
        metrics: &mut RenderMetrics,
    ) -> Result<(), RasterError> {
        match op {
            DrawOp::FillRect { rect, color } if !rect.is_empty() => {
                scene.set_blend_mode(to_blend(style.blend_mode));
                scene.set_paint(to_alpha_color(*color, style.fill_alpha));
                scene.fill_rect(&to_krect(*rect));
            }
            DrawOp::GradientRect { rect, x0, y0, x1, y1, has_clip_halfplane, stops }
                if !rect.is_empty() && !stops.is_empty() =>
            {
                let grad = build_linear_gradient(*x0, *y0, *x1, *y1, stops, style.fill_alpha);
                let mut pushed_hp = false;
                if *has_clip_halfplane
                    && let Some(poly) = build_gradient_halfplane_poly(canvas_tf, *x0, *y0, *x1, *y1, clip_area)
                {
                    scene.set_transform(Affine::IDENTITY);
                    scene.set_fill_rule(Fill::NonZero);
                    scene.push_clip_path(&poly);
                    scene.set_transform(to_affine(canvas_tf));
                    pushed_hp = true;
                    metrics.gradient_halfplane_count += 1;
                }
                scene.set_blend_mode(to_blend(style.blend_mode));
                scene.set_paint(grad);
                scene.fill_rect(&to_krect(*rect));
                if pushed_hp {
                    scene.pop_clip();
                }
            }
            DrawOp::RadialGradientRect { rect, cx0, cy0, r0, cx1, cy1, r1, stops }
                if !rect.is_empty() && !stops.is_empty() =>
            {
                scene.set_blend_mode(to_blend(style.blend_mode));
                scene.set_paint(build_radial_gradient(*cx0, *cy0, *r0, *cx1, *cy1, *r1, stops, style.fill_alpha));
                scene.fill_rect(&to_krect(*rect));
            }
            DrawOp::PatternRect { rect, img_id, img_ver, tile_w, tile_h, sample_mode }
                if !rect.is_empty() && *tile_w > 0.0 && *tile_h > 0.0 =>
            {
                let img = self.images.get(&(*img_id, *img_ver)).ok_or_else(|| {
                    RasterError::MissingResource(vec![ResourceRef::image(*img_id, *img_ver)])
                })?;
                scene.set_blend_mode(to_blend(style.blend_mode));
                scene.set_paint(Image {
                    image: ImageSource::external_texture(img.entry.texture_id, TextureRegion::Full, true),
                    sampler: ImageSampler {
                        x_extend: Extend::Repeat,
                        y_extend: Extend::Repeat,
                        quality: pick_image_quality(*sample_mode),
                        alpha: style.fill_alpha.clamp(0.0, 1.0),
                    },
                });
                scene.set_paint_transform(
                    Affine::translate((rect.x, rect.y))
                        * Affine::scale_non_uniform(*tile_w / f64::from(img.entry.width), *tile_h / f64::from(img.entry.height)),
                );
                scene.fill_rect(&to_krect(*rect));
                scene.reset_paint_transform();
            }
            DrawOp::StrokeRect { rect, stroke_w, color, raster_mode } => {
                scene.set_blend_mode(to_blend(style.blend_mode));
                scene.set_paint(to_alpha_color(*color, style.stroke_alpha));
                scene.set_stroke(build_stroke(&style, *stroke_w, None));
                if matches!(raster_mode, RasterMode::Integer) && canvas_tf.b == 0.0 && canvas_tf.c == 0.0 {
                    let (ax, ay) = canvas_tf.transform_point(rect.x, rect.y);
                    let (bx, by) = canvas_tf.transform_point(rect.right(), rect.bottom());
                    let (lx, rx) = pixel_edges(ax.min(bx), ax.max(bx));
                    let (ty, by_) = pixel_edges(ay.min(by), ay.max(by));
                    scene.set_transform(Affine::IDENTITY);
                    scene.stroke_rect(&KRect::new(lx + 0.5, ty + 0.5, rx - 0.5, by_ - 0.5));
                    scene.set_transform(to_affine(canvas_tf));
                } else {
                    if pixel_centers {
                        scene.set_transform(to_affine(Mat2D::translate(0.5, 0.5).multiply(canvas_tf)));
                    }
                    scene.stroke_rect(&to_krect(*rect));
                    if pixel_centers {
                        scene.set_transform(to_affine(canvas_tf));
                    }
                }
            }
            DrawOp::Glyphs { face_id, face_ver, font_size, color, integer_snap, glyphs } if *font_size > 0.0 => {
                let do_snap = *integer_snap || global_int_glyphs;
                let paint = to_alpha_color(*color, style.fill_alpha);
                let blend = to_blend(style.blend_mode);
                for g in glyphs {
                    let (cx, cy) = canvas_tf.transform_point(g.x, g.y);
                    let (sx, sy) = snap_glyph_xy(cx, cy, do_snap);
                    let entry = assets
                        .glyphs
                        .resolve_glyph(
                            *face_id, *face_ver, g.glyph_id, *font_size, do_snap,
                            subpixel_phase_x(cx), [canvas_tf.a, canvas_tf.b, canvas_tf.c, canvas_tf.d],
                        )
                        .ok_or_else(|| RasterError::MissingResource(vec![ResourceRef::font_face(*face_id, *face_ver)]))?;
                    let em = *font_size / f64::from(entry.units_per_em);
                    scene.set_blend_mode(blend);
                    scene.set_paint(paint);
                    scene.set_fill_rule(Fill::NonZero);
                    scene.set_transform(to_affine(Mat2D {
                        a: canvas_tf.a * em, b: canvas_tf.b * em,
                        c: -canvas_tf.c * em, d: -canvas_tf.d * em, e: sx, f: sy,
                    }));
                    scene.fill_path(&entry.path);
                    metrics.glyphs_drawn += 1;
                }
                scene.set_transform(to_affine(canvas_tf));
            }
            DrawOp::Image { rect, img_id, img_ver, sample_mode } => {
                self.draw_image_ref(scene, *rect, *img_id, *img_ver, *sample_mode, style)?;
            }
            DrawOp::Path { is_stroke, even_odd, stroke_w, color, segs } => {
                let bp = segs_to_bezpath(segs);
                scene.set_blend_mode(to_blend(style.blend_mode));
                if *is_stroke {
                    scene.set_paint(to_alpha_color(*color, style.stroke_alpha));
                    scene.set_stroke(build_stroke(&style, *stroke_w, None));
                    scene.stroke_path(&bp);
                } else {
                    scene.set_fill_rule(if *even_odd { Fill::EvenOdd } else { Fill::NonZero });
                    scene.set_paint(to_alpha_color(*color, style.fill_alpha));
                    scene.fill_path(&bp);
                }
            }
            DrawOp::Tile { rect, rx, ry, color, .. } if !rect.is_empty() && *rx > 0 && *ry > 0 => {
                scene.set_blend_mode(to_blend(style.blend_mode));
                scene.set_paint(to_alpha_color(*color, style.fill_alpha));
                for row in 0..*ry {
                    for col in 0..*rx {
                        let tx = rect.x + f64::from(col) * rect.w;
                        let ty = rect.y + f64::from(row) * rect.h;
                        scene.fill_rect(&KRect::new(tx, ty, tx + rect.w, ty + rect.h));
                    }
                }
            }
            DrawOp::ChartTile { rect, bars, .. } => {
                scene.set_blend_mode(to_blend(style.blend_mode));
                if !rect.is_empty() {
                    scene.set_paint(to_alpha_color(Rgba8::new(245, 247, 250, 255), style.fill_alpha));
                    scene.fill_rect(&to_krect(*rect));
                    scene.set_paint(to_alpha_color(Rgba8::new(180, 190, 200, 255), style.stroke_alpha));
                    scene.set_stroke(build_stroke(&style, 1.0, None));
                    scene.stroke_rect(&to_krect(*rect));
                }
                for bar in bars {
                    if !bar.rect.is_empty() {
                        scene.set_paint(to_alpha_color(bar.color, style.fill_alpha));
                        scene.fill_rect(&to_krect(bar.rect));
                    }
                }
            }
            DrawOp::OutlinedPath { stroke_w, fill, stroke, even_odd, segs } => {
                let bp = segs_to_bezpath(segs);
                scene.set_blend_mode(to_blend(style.blend_mode));
                if fill.a > 0 {
                    scene.set_fill_rule(if *even_odd { Fill::EvenOdd } else { Fill::NonZero });
                    scene.set_paint(to_alpha_color(*fill, style.fill_alpha));
                    scene.fill_path(&bp);
                }
                if stroke.a > 0 && *stroke_w > 0.0 {
                    scene.set_paint(to_alpha_color(*stroke, style.stroke_alpha));
                    scene.set_stroke(build_stroke(&style, *stroke_w, None));
                    scene.stroke_path(&bp);
                }
            }
            DrawOp::DashedPath { stroke_w, color, dash_offset, dashes, segs } => {
                scene.set_blend_mode(to_blend(style.blend_mode));
                scene.set_paint(to_alpha_color(*color, style.stroke_alpha));
                scene.set_stroke(build_stroke(&style, *stroke_w, Some((dashes, *dash_offset))));
                scene.stroke_path(&segs_to_bezpath(segs));
            }
            DrawOp::RectangleDashedPath { rect, stroke_w, color, dash_offset, dashes } => {
                scene.set_blend_mode(to_blend(style.blend_mode));
                scene.set_paint(to_alpha_color(*color, style.stroke_alpha));
                scene.set_stroke(build_stroke(&style, *stroke_w, Some((dashes, *dash_offset))));
                scene.stroke_rect(&to_krect(*rect));
            }
            DrawOp::TextRule { x0, y0, x1, y1, thickness, color, integer_snap } => {
                scene.set_blend_mode(to_blend(style.blend_mode));
                scene.set_paint(to_alpha_color(*color, style.stroke_alpha));
                if *integer_snap && (y0 - y1).abs() < 1e-6 && canvas_tf.b == 0.0 && canvas_tf.c == 0.0 {
                    let (ax, ay) = canvas_tf.transform_point(*x0, *y0);
                    let (bx, _) = canvas_tf.transform_point(*x1, *y1);
                    let sy = ay.floor();
                    let h = (*thickness * canvas_tf.d.abs()).max(1.0).round();
                    scene.set_transform(Affine::IDENTITY);
                    scene.fill_rect(&KRect::new(ax.min(bx), sy, ax.max(bx), sy + h));
                    scene.set_transform(to_affine(canvas_tf));
                } else {
                    let mut bp = BezPath::new();
                    bp.move_to((*x0, *y0));
                    bp.line_to((*x1, *y1));
                    scene.set_stroke(build_stroke(&style, *thickness, None));
                    scene.stroke_path(&bp);
                }
            }
            DrawOp::ImageRow { x, y, item_w, item_h, gap, images } => {
                for (i, &(img_id, img_ver)) in images.iter().enumerate() {
                    let dest = Rect::new(*x + i as f64 * (*item_w + *gap), *y, *item_w, *item_h);
                    self.draw_image_ref(scene, dest, img_id, img_ver, SampleMode::Auto, style)?;
                }
            }
            DrawOp::ImageFrame { x, y, w, h, border_w, border_rgba, img_id, img_ver, sample_mode } => {
                let inset = border_w.max(0.0);
                let inner = if *w > 2.0 * inset && *h > 2.0 * inset {
                    Rect::new(*x + inset, *y + inset, *w - 2.0 * inset, *h - 2.0 * inset)
                } else {
                    Rect::new(*x, *y, *w, *h)
                };
                self.draw_image_ref(scene, inner, *img_id, *img_ver, *sample_mode, style)?;
                if *border_w > 0.0 && border_rgba.a > 0 {
                    scene.set_blend_mode(to_blend(style.blend_mode));
                    scene.set_paint(to_alpha_color(*border_rgba, style.stroke_alpha));
                    scene.set_stroke(build_stroke(&style, *border_w, None));
                    scene.stroke_rect(&to_krect(Rect::new(*x, *y, *w, *h)));
                }
            }
            DrawOp::BitmapGlyph { rect, img_id, img_ver, color, integer_snap } if !rect.is_empty() => {
                let entry = self.ensure_tinted_image(assets, *img_id, *img_ver, *color)?;
                let (cx, cy) = canvas_tf.transform_point(rect.x, rect.y);
                let (dx, dy) = if *integer_snap || global_int_glyphs { (cx.floor(), cy.floor()) } else { (cx, cy) };
                let dw = rect.w * canvas_tf.a.abs();
                let dh = rect.h * canvas_tf.d.abs();
                scene.set_transform(Affine::IDENTITY);
                scene.set_blend_mode(to_blend(style.blend_mode));
                scene.set_paint(Image {
                    image: ImageSource::external_texture(entry.texture_id, TextureRegion::Full, true),
                    sampler: ImageSampler {
                        x_extend: Extend::Pad,
                        y_extend: Extend::Pad,
                        quality: ImageQuality::Low,
                        alpha: style.fill_alpha.clamp(0.0, 1.0),
                    },
                });
                scene.set_paint_transform(
                    Affine::translate((dx, dy))
                        * Affine::scale_non_uniform(dw / f64::from(entry.width), dh / f64::from(entry.height)),
                );
                scene.fill_rect(&KRect::new(dx, dy, dx + dw, dy + dh));
                scene.reset_paint_transform();
                scene.set_transform(to_affine(canvas_tf));
            }
            _ => {}
        }
        Ok(())
    }

    fn draw_image_ref(
        &self,
        scene: &mut Scene,
        dest: Rect,
        img_id: u64,
        img_ver: u64,
        sample_mode: SampleMode,
        style: StyleSpec,
    ) -> Result<(), RasterError> {
        if dest.is_empty() {
            return Ok(());
        }
        let img = self.images.get(&(img_id, img_ver)).ok_or_else(|| {
            RasterError::MissingResource(vec![ResourceRef::image(img_id, img_ver)])
        })?;
        scene.set_blend_mode(to_blend(style.blend_mode));
        scene.set_paint(Image {
            image: ImageSource::external_texture(img.entry.texture_id, TextureRegion::Full, true),
            sampler: ImageSampler {
                x_extend: Extend::Pad,
                y_extend: Extend::Pad,
                quality: pick_image_quality(sample_mode),
                alpha: style.fill_alpha.clamp(0.0, 1.0),
            },
        });
        scene.set_paint_transform(
            Affine::translate((dest.x, dest.y))
                * Affine::scale_non_uniform(dest.w / f64::from(img.entry.width), dest.h / f64::from(img.entry.height)),
        );
        scene.fill_rect(&to_krect(dest));
        scene.reset_paint_transform();
        Ok(())
    }
}

fn rect_bezpath(r: Rect) -> BezPath {
    let mut bp = BezPath::new();
    let kr = to_krect(r);
    bp.move_to((kr.x0, kr.y0));
    bp.line_to((kr.x1, kr.y0));
    bp.line_to((kr.x1, kr.y1));
    bp.line_to((kr.x0, kr.y1));
    bp.close_path();
    bp
}

fn push_gpu_clip(
    scene: &mut Scene,
    clip: &ClipSpec,
    transform: Mat2D,
    clip_bounds: &mut Option<Rect>,
    target_rect: Rect,
) -> u8 {
    match clip {
        ClipSpec::Rect(r) => {
            let dev = transform_rect_bbox(transform, *r);
            *clip_bounds = Some(match *clip_bounds {
                Some(p) => p.intersect(dev).unwrap_or(Rect::new(0.0, 0.0, 0.0, 0.0)),
                None => dev,
            });
            scene.set_transform(to_affine(transform));
            scene.set_fill_rule(Fill::NonZero);
            scene.push_clip_rect(&to_krect(*r));
            1
        }
        ClipSpec::Path { even_odd, segs } => {
            scene.set_transform(to_affine(transform));
            scene.set_fill_rule(if *even_odd { Fill::EvenOdd } else { Fill::NonZero });
            scene.push_clip_path(&segs_to_bezpath(segs));
            1
        }
        ClipSpec::GradientHalfPlane { x0, y0, x1, y1, keep_positive } => {
            let area = clip_bounds.unwrap_or(target_rect);
            if let Some(poly) = build_single_halfplane_poly(transform, *x0, *y0, *x1, *y1, *keep_positive, area) {
                scene.set_transform(Affine::IDENTITY);
                scene.set_fill_rule(Fill::NonZero);
                scene.push_clip_path(&poly);
                scene.set_transform(to_affine(transform));
                return 1;
            }
            0
        }
    }
}

#[allow(clippy::too_many_arguments)]
fn restore_gpu_state(
    scene: &mut Scene,
    prev: SavedGpuState,
    transform: &mut Mat2D,
    style: &mut StyleSpec,
    pixel_centers: &mut bool,
    integer_screen_glyphs: &mut bool,
    clip_bounds: &mut Option<Rect>,
    current_mask_bytes: &mut u64,
    empty_mask_depth: &mut u32,
) {
    if let Some(mf) = prev.mask_frame {
        if let Some(tid) = mf.texture_id {
            scene.push_blend_layer(PenikoBlendMode::new(Mix::Normal, Compose::DestIn));
            scene.set_transform(Affine::IDENTITY);
            scene.set_blend_mode(PenikoBlendMode::new(Mix::Normal, Compose::SrcOver));
            scene.set_paint(Image {
                image: ImageSource::external_texture(tid, TextureRegion::Full, true),
                sampler: ImageSampler { x_extend: Extend::Pad, y_extend: Extend::Pad, quality: ImageQuality::Low, alpha: 1.0 },
            });
            scene.set_paint_transform(Affine::translate((f64::from(mf.bx), f64::from(mf.by))));
            scene.fill_rect(&KRect::new(f64::from(mf.bx), f64::from(mf.by), f64::from(mf.bx + mf.bw), f64::from(mf.by + mf.bh)));
            scene.reset_paint_transform();
            scene.pop_layer(); // DestIn
            scene.pop_layer(); // outer group layer
            *current_mask_bytes = current_mask_bytes.saturating_sub(mf.mask_bytes);
        } else {
            *empty_mask_depth = empty_mask_depth.saturating_sub(1);
        }
    } else {
        for _ in 0..prev.clip_count {
            scene.pop_clip();
        }
        if prev.layer_pushed {
            scene.pop_layer();
        }
    }
    *transform = prev.transform;
    *style = prev.style;
    *pixel_centers = prev.pixel_centers;
    *integer_screen_glyphs = prev.integer_screen_glyphs;
    *clip_bounds = prev.clip_bounds;
    scene.set_transform(to_affine(*transform));
}
