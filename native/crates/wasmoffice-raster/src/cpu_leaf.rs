//! Leaf WOSC v2 draw opcode execution on Vello CPU (`ExecEnv` methods).

use std::sync::Arc;

use vello_common::kurbo::{Affine, BezPath, Rect as KRect};
use vello_common::paint::{Image, ImageSource};
use vello_common::peniko::{Extend, Fill, ImageSampler};

use crate::cpu_ops::*;
use crate::cpu_renderer::ExecEnv;
use crate::error::RasterError;
use crate::glyph_cache::{snap_glyph_xy, subpixel_phase_x};
use crate::wosc::*;

impl<'a> ExecEnv<'a> {
    pub(crate) fn draw_leaf_op(&mut self, op: &DrawOp) -> Result<(), RasterError> {
        let Some((_, _)) = self.active_ctx_and_origin() else {
            return Ok(());
        };
        let canvas_tf = self.transform;
        let style = self.style;
        let pixel_centers = self.pixel_centers;
        let global_int_glyphs = self.integer_screen_glyphs;
        let clip_area = self.clip_bounds.unwrap_or(self.target_rect);

        match op {
            DrawOp::FillRect { rect, color } => {
                if rect.is_empty() {
                    return Ok(());
                }
                let (ctx, _) = self.active_ctx_and_origin().unwrap();
                ctx.set_blend_mode(to_blend(style.blend_mode));
                ctx.set_paint(to_alpha_color(*color, style.fill_alpha));
                ctx.fill_rect(&to_krect(*rect));
            }
            DrawOp::GradientRect {
                rect,
                x0,
                y0,
                x1,
                y1,
                has_clip_halfplane,
                stops,
            } => {
                if rect.is_empty() || stops.is_empty() {
                    return Ok(());
                }
                let grad = build_linear_gradient(*x0, *y0, *x1, *y1, stops, style.fill_alpha);
                let mut pushed_hp = false;
                if *has_clip_halfplane
                    && let Some(poly) =
                        build_gradient_halfplane_poly(canvas_tf, *x0, *y0, *x1, *y1, clip_area)
                {
                    let (ctx, (ox, oy)) = self.active_ctx_and_origin().unwrap();
                    ctx.set_transform(to_affine(Mat2D::translate(-ox, -oy)));
                    ctx.set_fill_rule(Fill::NonZero);
                    ctx.push_clip_path(&poly);
                    let local = Mat2D::translate(-ox, -oy).multiply(canvas_tf);
                    ctx.set_transform(to_affine(local));
                    pushed_hp = true;
                    self.metrics.gradient_halfplane_count += 1;
                }
                let (ctx, _) = self.active_ctx_and_origin().unwrap();
                ctx.set_blend_mode(to_blend(style.blend_mode));
                ctx.set_paint(grad);
                ctx.fill_rect(&to_krect(*rect));
                if pushed_hp {
                    ctx.pop_clip();
                }
            }
            DrawOp::RadialGradientRect {
                rect,
                cx0,
                cy0,
                r0,
                cx1,
                cy1,
                r1,
                stops,
            } => {
                if rect.is_empty() || stops.is_empty() {
                    return Ok(());
                }
                let grad = build_radial_gradient(
                    *cx0,
                    *cy0,
                    *r0,
                    *cx1,
                    *cy1,
                    *r1,
                    stops,
                    style.fill_alpha,
                );
                let (ctx, _) = self.active_ctx_and_origin().unwrap();
                ctx.set_blend_mode(to_blend(style.blend_mode));
                ctx.set_paint(grad);
                ctx.fill_rect(&to_krect(*rect));
            }
            DrawOp::PatternRect {
                rect,
                img_id,
                img_ver,
                tile_w,
                tile_h,
                sample_mode,
            } => {
                if rect.is_empty() || *tile_w <= 0.0 || *tile_h <= 0.0 {
                    return Ok(());
                }
                self.assets.touch_image(*img_id, *img_ver);
                let asset = self
                    .assets
                    .image(*img_id, *img_ver)
                    .ok_or_else(|| RasterError::MissingResource(vec![ResourceRef::image(*img_id, *img_ver)]))?
                    .clone();
                let sx = *tile_w / f64::from(asset.width);
                let sy = *tile_h / f64::from(asset.height);
                let (ctx, _) = self.active_ctx_and_origin().unwrap();
                ctx.set_blend_mode(to_blend(style.blend_mode));
                ctx.set_paint(Image {
                    image: ImageSource::Pixmap(asset.premul),
                    sampler: ImageSampler {
                        x_extend: Extend::Repeat,
                        y_extend: Extend::Repeat,
                        quality: pick_image_quality(*sample_mode),
                        alpha: style.fill_alpha.clamp(0.0, 1.0),
                    },
                });
                ctx.set_paint_transform(
                    Affine::translate((rect.x, rect.y)) * Affine::scale_non_uniform(sx, sy),
                );
                ctx.fill_rect(&to_krect(*rect));
                ctx.reset_paint_transform();
            }
            DrawOp::StrokeRect {
                rect,
                stroke_w,
                color,
                raster_mode,
            } => {
                let (ctx, (ox, oy)) = self.active_ctx_and_origin().unwrap();
                ctx.set_blend_mode(to_blend(style.blend_mode));
                ctx.set_paint(to_alpha_color(*color, style.stroke_alpha));
                ctx.set_stroke(build_stroke(&style, *stroke_w, None));
                let axis_aligned = canvas_tf.b == 0.0 && canvas_tf.c == 0.0;
                if matches!(raster_mode, RasterMode::Integer) && axis_aligned {
                    let (ax, ay) = canvas_tf.transform_point(rect.x, rect.y);
                    let (bx, by) = canvas_tf.transform_point(rect.right(), rect.bottom());
                    let (lx, rx) = pixel_edges(ax.min(bx), ax.max(bx));
                    let (ty, by_) = pixel_edges(ay.min(by), ay.max(by));
                    ctx.set_transform(Affine::translate((-ox, -oy)));
                    ctx.stroke_rect(&KRect::new(lx + 0.5, ty + 0.5, rx - 0.5, by_ - 0.5));
                    self.apply_canvas_transform(canvas_tf);
                } else {
                    if pixel_centers {
                        let local = Mat2D::translate(-ox + 0.5, -oy + 0.5).multiply(canvas_tf);
                        ctx.set_transform(to_affine(local));
                    }
                    ctx.stroke_rect(&to_krect(*rect));
                    if pixel_centers {
                        self.apply_canvas_transform(canvas_tf);
                    }
                }
            }
            DrawOp::Glyphs {
                face_id,
                face_ver,
                font_size,
                color,
                integer_snap,
                glyphs,
            } => {
                if *font_size <= 0.0 {
                    return Ok(());
                }
                let do_snap = *integer_snap || global_int_glyphs;
                let paint = to_alpha_color(*color, style.fill_alpha);
                let blend = to_blend(style.blend_mode);
                for g in glyphs {
                    let (cx, cy) = canvas_tf.transform_point(g.x, g.y);
                    let (sx, sy) = snap_glyph_xy(cx, cy, do_snap);
                    let phase = subpixel_phase_x(cx);
                    let entry = self
                        .assets
                        .glyphs
                        .resolve_glyph(
                            *face_id,
                            *face_ver,
                            g.glyph_id,
                            *font_size,
                            do_snap,
                            phase,
                            [canvas_tf.a, canvas_tf.b, canvas_tf.c, canvas_tf.d],
                        )
                        .ok_or_else(|| {
                            RasterError::MissingResource(vec![ResourceRef::font_face(
                                *face_id, *face_ver,
                            )])
                        })?;
                    let em_scale = *font_size / f64::from(entry.units_per_em);
                    let (_, (ox, oy)) = self.active_ctx_and_origin().unwrap();
                    let gtf = Mat2D {
                        a: canvas_tf.a * em_scale,
                        b: canvas_tf.b * em_scale,
                        c: -canvas_tf.c * em_scale,
                        d: -canvas_tf.d * em_scale,
                        e: sx - ox,
                        f: sy - oy,
                    };
                    let (ctx, _) = self.active_ctx_and_origin().unwrap();
                    ctx.set_blend_mode(blend);
                    ctx.set_paint(paint);
                    ctx.set_fill_rule(Fill::NonZero);
                    ctx.set_transform(to_affine(gtf));
                    ctx.fill_path(&entry.path);
                    self.metrics.glyphs_drawn += 1;
                }
                self.apply_canvas_transform(canvas_tf);
            }
            DrawOp::Image {
                rect,
                img_id,
                img_ver,
                sample_mode,
            } => {
                self.draw_image_ref(*rect, *img_id, *img_ver, *sample_mode, style)?;
            }
            DrawOp::Path {
                is_stroke,
                even_odd,
                stroke_w,
                color,
                segs,
            } => {
                let bp = segs_to_bezpath(segs);
                let (ctx, _) = self.active_ctx_and_origin().unwrap();
                ctx.set_blend_mode(to_blend(style.blend_mode));
                if *is_stroke {
                    ctx.set_paint(to_alpha_color(*color, style.stroke_alpha));
                    ctx.set_stroke(build_stroke(&style, *stroke_w, None));
                    ctx.stroke_path(&bp);
                } else {
                    ctx.set_fill_rule(if *even_odd {
                        Fill::EvenOdd
                    } else {
                        Fill::NonZero
                    });
                    ctx.set_paint(to_alpha_color(*color, style.fill_alpha));
                    ctx.fill_path(&bp);
                }
            }
            DrawOp::Tile {
                rect, rx, ry, color, ..
            } => {
                if rect.is_empty() || *rx == 0 || *ry == 0 {
                    return Ok(());
                }
                let (ctx, _) = self.active_ctx_and_origin().unwrap();
                ctx.set_blend_mode(to_blend(style.blend_mode));
                ctx.set_paint(to_alpha_color(*color, style.fill_alpha));
                for row in 0..*ry {
                    for col in 0..*rx {
                        let tx = rect.x + f64::from(col) * rect.w;
                        let ty = rect.y + f64::from(row) * rect.h;
                        ctx.fill_rect(&KRect::new(tx, ty, tx + rect.w, ty + rect.h));
                    }
                }
            }
            DrawOp::ChartTile { rect, bars, .. } => {
                let (ctx, _) = self.active_ctx_and_origin().unwrap();
                ctx.set_blend_mode(to_blend(style.blend_mode));
                if !rect.is_empty() {
                    ctx.set_paint(to_alpha_color(Rgba8::new(245, 247, 250, 255), style.fill_alpha));
                    ctx.fill_rect(&to_krect(*rect));
                    ctx.set_paint(to_alpha_color(Rgba8::new(180, 190, 200, 255), style.stroke_alpha));
                    ctx.set_stroke(build_stroke(&style, 1.0, None));
                    ctx.stroke_rect(&to_krect(*rect));
                }
                for bar in bars {
                    if !bar.rect.is_empty() {
                        ctx.set_paint(to_alpha_color(bar.color, style.fill_alpha));
                        ctx.fill_rect(&to_krect(bar.rect));
                    }
                }
            }
            DrawOp::OutlinedPath {
                stroke_w,
                fill,
                stroke,
                even_odd,
                segs,
            } => {
                let bp = segs_to_bezpath(segs);
                let (ctx, _) = self.active_ctx_and_origin().unwrap();
                ctx.set_blend_mode(to_blend(style.blend_mode));
                if fill.a > 0 {
                    ctx.set_fill_rule(if *even_odd {
                        Fill::EvenOdd
                    } else {
                        Fill::NonZero
                    });
                    ctx.set_paint(to_alpha_color(*fill, style.fill_alpha));
                    ctx.fill_path(&bp);
                }
                if stroke.a > 0 && *stroke_w > 0.0 {
                    ctx.set_paint(to_alpha_color(*stroke, style.stroke_alpha));
                    ctx.set_stroke(build_stroke(&style, *stroke_w, None));
                    ctx.stroke_path(&bp);
                }
            }
            DrawOp::DashedPath {
                stroke_w,
                color,
                dash_offset,
                dashes,
                segs,
            } => {
                let bp = segs_to_bezpath(segs);
                let (ctx, _) = self.active_ctx_and_origin().unwrap();
                ctx.set_blend_mode(to_blend(style.blend_mode));
                ctx.set_paint(to_alpha_color(*color, style.stroke_alpha));
                ctx.set_stroke(build_stroke(&style, *stroke_w, Some((dashes, *dash_offset))));
                ctx.stroke_path(&bp);
            }
            DrawOp::RectangleDashedPath {
                rect,
                stroke_w,
                color,
                dash_offset,
                dashes,
            } => {
                let (ctx, _) = self.active_ctx_and_origin().unwrap();
                ctx.set_blend_mode(to_blend(style.blend_mode));
                ctx.set_paint(to_alpha_color(*color, style.stroke_alpha));
                ctx.set_stroke(build_stroke(&style, *stroke_w, Some((dashes, *dash_offset))));
                ctx.stroke_rect(&to_krect(*rect));
            }
            DrawOp::TextRule {
                x0,
                y0,
                x1,
                y1,
                thickness,
                color,
                integer_snap,
            } => {
                let (ctx, (ox, oy)) = self.active_ctx_and_origin().unwrap();
                ctx.set_blend_mode(to_blend(style.blend_mode));
                ctx.set_paint(to_alpha_color(*color, style.stroke_alpha));
                if *integer_snap && (y0 - y1).abs() < 1e-6 && canvas_tf.b == 0.0 && canvas_tf.c == 0.0 {
                    let (ax, ay) = canvas_tf.transform_point(*x0, *y0);
                    let (bx, _) = canvas_tf.transform_point(*x1, *y1);
                    let sy = ay.floor();
                    let h = (*thickness * canvas_tf.d.abs()).max(1.0).round();
                    ctx.set_transform(Affine::translate((-ox, -oy)));
                    ctx.fill_rect(&KRect::new(ax.min(bx), sy, ax.max(bx), sy + h));
                    self.apply_canvas_transform(canvas_tf);
                } else {
                    let mut bp = BezPath::new();
                    bp.move_to((*x0, *y0));
                    bp.line_to((*x1, *y1));
                    ctx.set_stroke(build_stroke(&style, *thickness, None));
                    ctx.stroke_path(&bp);
                }
            }
            DrawOp::ImageRow {
                x,
                y,
                item_w,
                item_h,
                gap,
                images,
            } => {
                for (i, &(img_id, img_ver)) in images.iter().enumerate() {
                    let dest = Rect::new(*x + i as f64 * (*item_w + *gap), *y, *item_w, *item_h);
                    self.draw_image_ref(dest, img_id, img_ver, SampleMode::Auto, style)?;
                }
            }
            DrawOp::ImageFrame {
                x,
                y,
                w,
                h,
                border_w,
                border_rgba,
                img_id,
                img_ver,
                sample_mode,
            } => {
                let inset = border_w.max(0.0);
                let inner = if *w > 2.0 * inset && *h > 2.0 * inset {
                    Rect::new(*x + inset, *y + inset, *w - 2.0 * inset, *h - 2.0 * inset)
                } else {
                    Rect::new(*x, *y, *w, *h)
                };
                self.draw_image_ref(inner, *img_id, *img_ver, *sample_mode, style)?;
                if *border_w > 0.0 && border_rgba.a > 0 {
                    let (ctx, _) = self.active_ctx_and_origin().unwrap();
                    ctx.set_blend_mode(to_blend(style.blend_mode));
                    ctx.set_paint(to_alpha_color(*border_rgba, style.stroke_alpha));
                    ctx.set_stroke(build_stroke(&style, *border_w, None));
                    ctx.stroke_rect(&to_krect(Rect::new(*x, *y, *w, *h)));
                }
            }
            DrawOp::BitmapGlyph {
                rect,
                img_id,
                img_ver,
                color,
                integer_snap,
            } => {
                if rect.is_empty() {
                    return Ok(());
                }
                self.assets.touch_image(*img_id, *img_ver);
                let asset = self
                    .assets
                    .image(*img_id, *img_ver)
                    .ok_or_else(|| RasterError::MissingResource(vec![ResourceRef::image(*img_id, *img_ver)]))?
                    .clone();
                let mut tinted = vec![0u8; asset.straight_rgba.len()];
                for (src, dst) in asset
                    .straight_rgba
                    .as_chunks::<4>()
                    .0
                    .iter()
                    .zip(tinted.as_chunks_mut::<4>().0.iter_mut())
                {
                    let mask_a = (u32::from(src[3]) * u32::from(color.a) + 127) / 255;
                    dst[0] = ((u32::from(color.r) * mask_a + 127) / 255) as u8;
                    dst[1] = ((u32::from(color.g) * mask_a + 127) / 255) as u8;
                    dst[2] = ((u32::from(color.b) * mask_a + 127) / 255) as u8;
                    dst[3] = mask_a as u8;
                }
                let pm = Arc::new(bytes_to_pixmap(asset.width, asset.height, tinted));
                let (dx, dy) = if *integer_snap || global_int_glyphs {
                    let (cx, cy) = canvas_tf.transform_point(rect.x, rect.y);
                    (cx.floor(), cy.floor())
                } else {
                    canvas_tf.transform_point(rect.x, rect.y)
                };
                let (ctx, (ox, oy)) = self.active_ctx_and_origin().unwrap();
                let lx = dx - ox;
                let ly = dy - oy;
                let dw = rect.w * canvas_tf.a.abs();
                let dh = rect.h * canvas_tf.d.abs();
                ctx.set_transform(Affine::IDENTITY);
                ctx.set_blend_mode(to_blend(style.blend_mode));
                ctx.set_paint(Image {
                    image: ImageSource::Pixmap(pm),
                    sampler: ImageSampler {
                        x_extend: Extend::Pad,
                        y_extend: Extend::Pad,
                        quality: vello_common::peniko::ImageQuality::Low,
                        alpha: style.fill_alpha.clamp(0.0, 1.0),
                    },
                });
                ctx.set_paint_transform(
                    Affine::translate((lx, ly))
                        * Affine::scale_non_uniform(
                            dw / f64::from(asset.width),
                            dh / f64::from(asset.height),
                        ),
                );
                ctx.fill_rect(&KRect::new(lx, ly, lx + dw, ly + dh));
                ctx.reset_paint_transform();
                self.apply_canvas_transform(canvas_tf);
            }
            _ => {}
        }
        Ok(())
    }

    fn draw_image_ref(
        &mut self,
        dest: Rect,
        img_id: u64,
        img_ver: u64,
        sample_mode: SampleMode,
        style: StyleSpec,
    ) -> Result<(), RasterError> {
        if dest.is_empty() {
            return Ok(());
        }
        self.assets.touch_image(img_id, img_ver);
        let asset = self
            .assets
            .image(img_id, img_ver)
            .ok_or_else(|| RasterError::MissingResource(vec![ResourceRef::image(img_id, img_ver)]))?
            .clone();
        let iw = f64::from(asset.width);
        let ih = f64::from(asset.height);
        let (ctx, _) = self.active_ctx_and_origin().unwrap();
        ctx.set_blend_mode(to_blend(style.blend_mode));
        ctx.set_paint(Image {
            image: ImageSource::Pixmap(asset.premul),
            sampler: ImageSampler {
                x_extend: Extend::Pad,
                y_extend: Extend::Pad,
                quality: pick_image_quality(sample_mode),
                alpha: style.fill_alpha.clamp(0.0, 1.0),
            },
        });
        ctx.set_paint_transform(
            Affine::translate((dest.x, dest.y))
                * Affine::scale_non_uniform(dest.w / iw, dest.h / ih),
        );
        ctx.fill_rect(&to_krect(dest));
        ctx.reset_paint_transform();
        Ok(())
    }
}
