//! Gradient, pattern, and image painting methods for `RasterSurface`.

use tiny_skia::{FillRule, PathBuilder};

use crate::color::{clamp_byte, parse_css_color};
use crate::cursor::{GradientStop, ImageCrop, SceneRect};
use crate::error::RasterError;
use crate::path::{
    parse_gradient_stops, rect_to_skia_path, sample_linear_gradient, sample_radial_gradient,
};
use crate::surface::{CompositeOp, DecodedRasterImage, RasterSurface, to_skia_transform};
use crate::surface_mask::TrackedMask;

impl RasterSurface {
    pub fn fill_gradient_rect(
        &mut self,
        rect: SceneRect,
        stops: &[GradientStop],
        circles: Option<[f64; 6]>,
        alpha_scale: f64,
    ) -> Result<(), RasterError> {
        if rect.width == 0.0 || rect.height == 0.0 || alpha_scale <= 0.0 {
            return Ok(());
        }
        let Some(inv) = self.transform.invert() else {
            return Ok(());
        };
        let parsed = parse_gradient_stops(stops)?;
        let Some(path) = rect_to_skia_path(rect.x, rect.y, rect.width, rect.height) else {
            return Ok(());
        };
        let mut cov_mask = TrackedMask::new(
            self.width,
            self.height,
            self.tracker_ref(),
            "gradient-mask",
        )?;
        cov_mask
            .mask_mut()
            .fill_path(&path, FillRule::Winding, true, to_skia_transform(self.transform));
        let [l, t, r, b] = self.clip_rect;
        let w = self.width as usize;
        let blend = self.style.blend;
        let mdata = cov_mask.data();
        for py in t..b {
            let row = (py as usize) * w;
            for px in l..r {
                let cov = mdata[row + px as usize];
                if cov == 0 {
                    continue;
                }
                let (ux, uy) = inv.transform_point(px as f64 + 0.5, py as f64 + 0.5);
                let [sr, sg, sb, sa] = if let Some(c) = circles {
                    sample_radial_gradient(&parsed, c, ux, uy)
                } else {
                    sample_linear_gradient(
                        &parsed,
                        rect.x,
                        rect.y,
                        rect.x + rect.width,
                        rect.y,
                        ux,
                        uy,
                    )
                };
                if sa > 0 {
                    self.blend_pixel(
                        px,
                        py,
                        sr,
                        sg,
                        sb,
                        (sa as f64 / 255.0) * alpha_scale * (cov as f64 / 255.0),
                        blend,
                        CompositeOp::SourceOver,
                    );
                }
            }
        }
        Ok(())
    }

    #[allow(clippy::too_many_arguments)]
    pub fn fill_pattern_rect(
        &mut self,
        rect: SceneRect,
        period: f64,
        mask_bytes: &[u8],
        zero_color: &str,
        one_color: &str,
        screen_device: bool,
        alpha_scale: f64,
    ) -> Result<(), RasterError> {
        if rect.width == 0.0 || rect.height == 0.0 || !(period > 0.0) || alpha_scale <= 0.0 {
            return Ok(());
        }
        let Some(inv) = self.transform.invert() else {
            return Ok(());
        };
        let c0 = parse_css_color(zero_color)?;
        let c1 = parse_css_color(one_color)?;
        let m = self.transform;
        let use_screen = screen_device && m.b == 0.0 && m.c == 0.0 && m.a > 0.0 && m.d > 0.0;
        let step = period / 8.0;
        let origin_x = m.a * rect.x + m.e;
        let origin_y = m.d * rect.y + m.f;

        let Some(path) = rect_to_skia_path(rect.x, rect.y, rect.width, rect.height) else {
            return Ok(());
        };
        let mut cov_mask = TrackedMask::new(
            self.width,
            self.height,
            self.tracker_ref(),
            "pattern-mask",
        )?;
        cov_mask
            .mask_mut()
            .fill_path(&path, FillRule::Winding, true, to_skia_transform(m));
        let [l, t, r, b] = self.clip_rect;
        let w = self.width as usize;
        let blend = self.style.blend;
        let mdata = cov_mask.data();
        for py in t..b {
            let row = (py as usize) * w;
            for px in l..r {
                let cov = mdata[row + px as usize];
                if cov == 0 {
                    continue;
                }
                let (tx, ty) = if use_screen {
                    (
                        ((px as f64 - origin_x).floor() as i64).rem_euclid(8) as usize,
                        ((py as f64 - origin_y).floor() as i64).rem_euclid(8) as usize,
                    )
                } else {
                    let (ux, uy) = inv.transform_point(px as f64 + 0.5, py as f64 + 0.5);
                    (
                        ((ux / step).floor() as i64).rem_euclid(8) as usize,
                        ((uy / step).floor() as i64).rem_euclid(8) as usize,
                    )
                };
                let byte = mask_bytes.get(ty).copied().unwrap_or(0);
                let col = if ((byte >> (7 - tx)) & 1) == 1 { c1 } else { c0 };
                self.blend_pixel(
                    px,
                    py,
                    col[0],
                    col[1],
                    col[2],
                    (col[3] as f64 / 255.0) * alpha_scale * (cov as f64 / 255.0),
                    blend,
                    CompositeOp::SourceOver,
                );
            }
        }
        Ok(())
    }

    pub fn draw_rgba_image(
        &mut self,
        image: Option<&DecodedRasterImage>,
        dest: SceneRect,
        interpolate: Option<bool>,
        preserve_pixels: bool,
        crop: Option<ImageCrop>,
    ) -> Result<(), RasterError> {
        let Some(image) = image else {
            let box_rect = crop.map_or(dest, |c| c.visible);
            if !(box_rect.width > 0.0 && box_rect.height > 0.0) {
                return Ok(());
            }
            self.save()?;
            let res = (|| -> Result<(), RasterError> {
                self.clip_to_rect(box_rect.x, box_rect.y, box_rect.width, box_rect.height, None)?;
                self.fill_rect_raw(
                    box_rect.x,
                    box_rect.y,
                    box_rect.width,
                    box_rect.height,
                    [241, 245, 249, 255],
                    1.0,
                )?;
                let lw = box_rect.width.min(box_rect.height) / 40.0;
                let sc = [100u8, 116, 139, 255];
                if let Some(border) = rect_to_skia_path(box_rect.x, box_rect.y, box_rect.width, box_rect.height) {
                    self.stroke_skia_path(&border, sc, lw, 1.0, 0.0, 0.0)?;
                }
                let mut pb = PathBuilder::new();
                pb.move_to(box_rect.x as f32, box_rect.y as f32);
                pb.line_to((box_rect.x + box_rect.width) as f32, (box_rect.y + box_rect.height) as f32);
                pb.move_to((box_rect.x + box_rect.width) as f32, box_rect.y as f32);
                pb.line_to(box_rect.x as f32, (box_rect.y + box_rect.height) as f32);
                if let Some(cross) = pb.finish() {
                    self.stroke_skia_path(&cross, sc, lw, 1.0, 0.0, 0.0)?;
                }
                Ok(())
            })();
            let restore_res = self.restore();
            res?;
            restore_res?;
            return Ok(());
        };

        let expected = (image.width as usize)
            .checked_mul(image.height as usize)
            .and_then(|p| p.checked_mul(4));
        if image.width == 0
            || image.height == 0
            || dest.width == 0.0
            || dest.height == 0.0
            || expected != Some(image.rgba.len())
        {
            return Ok(());
        }
        if let Some(colors) = &image.colors {
            if colors.len() != image.rgba.len() {
                return Err(RasterError::InvalidOperation(
                    "image color plane dimensions differ".into(),
                ));
            }
        }
        let Some(inv) = self.transform.invert() else {
            return Ok(());
        };
        let alpha_scale = self.style.fill_alpha;
        if alpha_scale <= 0.0 {
            return Ok(());
        }

        let vis = crop.map_or(dest, |c| c.visible);
        let Some(path) = rect_to_skia_path(vis.x, vis.y, vis.width, vis.height) else {
            return Ok(());
        };
        let mut cov_mask = TrackedMask::new(
            self.width,
            self.height,
            self.tracker_ref(),
            "image-mask",
        )?;
        cov_mask
            .mask_mut()
            .fill_path(&path, FillRule::Winding, true, to_skia_transform(self.transform));

        let img_w = image.width as usize;
        let img_h = image.height as usize;
        let rgba = &image.rgba;
        let has_colors = image.colors.is_some();
        let rgb_src = image.colors.as_deref().unwrap_or(rgba);

        let scale_x = self.transform.a.hypot(self.transform.b) * dest.width.abs();
        let scale_y = self.transform.c.hypot(self.transform.d) * dest.height.abs();
        let enlarging = scale_x >= img_w as f64 && scale_y >= img_h as f64;
        let nearest =
            interpolate == Some(false) || (interpolate.is_none() && preserve_pixels && enlarging);
        let box_reduce = !nearest
            && scale_x < img_w as f64 * 0.75
            && scale_y < img_h as f64 * 0.75;
        let fp_x = (1.0f64).max(
            (inv.a * (img_w as f64 / dest.width)).abs()
                + (inv.c * (img_w as f64 / dest.width)).abs(),
        );
        let fp_y = (1.0f64).max(
            (inv.b * (img_h as f64 / dest.height)).abs()
                + (inv.d * (img_h as f64 / dest.height)).abs(),
        );

        let [l, t, r, b] = self.clip_rect;
        let w = self.width as usize;
        let blend = self.style.blend;
        let mdata = cov_mask.data();
        for py in t..b {
            let row = (py as usize) * w;
            for px in l..r {
                let cov = mdata[row + px as usize];
                if cov == 0 {
                    continue;
                }
                let (ux, uy) = inv.transform_point(px as f64 + 0.5, py as f64 + 0.5);
                let sx = ((ux - dest.x) / dest.width) * img_w as f64;
                let sy = ((uy - dest.y) / dest.height) * img_h as f64;
                let (sr, sg, sb, sa): (u8, u8, u8, f64);
                if nearest {
                    let tx = (sx.floor() as i64).clamp(0, img_w as i64 - 1) as usize;
                    let ty = (sy.floor() as i64).clamp(0, img_h as i64 - 1) as usize;
                    let at = (ty * img_w + tx) * 4;
                    sr = rgb_src[at];
                    sg = rgb_src[at + 1];
                    sb = rgb_src[at + 2];
                    sa = rgba[at + 3] as f64;
                } else if box_reduce {
                    let x0 = (sx - fp_x * 0.5).floor().max(0.0) as usize;
                    let x1 = (sx + fp_x * 0.5).ceil().min(img_w as f64).max(0.0) as usize;
                    let y0 = (sy - fp_y * 0.5).floor().max(0.0) as usize;
                    let y1 = (sy + fp_y * 0.5).ceil().min(img_h as f64).max(0.0) as usize;
                    let mut rs = 0.0f64;
                    let mut gs = 0.0f64;
                    let mut bs = 0.0f64;
                    let mut a_sum = 0.0f64;
                    let mut w_sum = 0.0f64;
                    let mut count = 0u64;
                    for ty in y0..y1 {
                        for tx in x0..x1 {
                            let at = (ty * img_w + tx) * 4;
                            let a = rgba[at + 3] as f64;
                            let wt = if has_colors { 255.0 } else { a };
                            rs += rgb_src[at] as f64 * wt;
                            gs += rgb_src[at + 1] as f64 * wt;
                            bs += rgb_src[at + 2] as f64 * wt;
                            a_sum += a;
                            w_sum += wt;
                            count += 1;
                        }
                    }
                    if count > 0 && a_sum > 0.0 {
                        let d = if w_sum > 0.0 { w_sum } else { 1.0 };
                        sr = clamp_byte(rs / d);
                        sg = clamp_byte(gs / d);
                        sb = clamp_byte(bs / d);
                        sa = clamp_byte(a_sum / count as f64) as f64;
                    } else {
                        sr = 0;
                        sg = 0;
                        sb = 0;
                        sa = 0.0;
                    }
                } else {
                    let cx = (sx - 0.5).clamp(0.0, (img_w - 1) as f64);
                    let cy = (sy - 0.5).clamp(0.0, (img_h - 1) as f64);
                    let ix0 = cx.floor() as usize;
                    let iy0 = cy.floor() as usize;
                    let ix1 = (ix0 + 1).min(img_w - 1);
                    let iy1 = (iy0 + 1).min(img_h - 1);
                    let fx = cx - ix0 as f64;
                    let fy = cy - iy0 as f64;
                    let w00 = (1.0 - fx) * (1.0 - fy);
                    let w10 = fx * (1.0 - fy);
                    let w01 = (1.0 - fx) * fy;
                    let w11 = fx * fy;
                    let i00 = (iy0 * img_w + ix0) * 4;
                    let i10 = (iy0 * img_w + ix1) * 4;
                    let i01 = (iy1 * img_w + ix0) * 4;
                    let i11 = (iy1 * img_w + ix1) * 4;
                    let a00 = rgba[i00 + 3] as f64;
                    let a10 = rgba[i10 + 3] as f64;
                    let a01 = rgba[i01 + 3] as f64;
                    let a11 = rgba[i11 + 3] as f64;
                    sa = a00 * w00 + a10 * w10 + a01 * w01 + a11 * w11;
                    if sa > 0.0 {
                        let d = if has_colors { 1.0 } else { sa };
                        let m00 = if has_colors { w00 } else { a00 * w00 };
                        let m10 = if has_colors { w10 } else { a10 * w10 };
                        let m01 = if has_colors { w01 } else { a01 * w01 };
                        let m11 = if has_colors { w11 } else { a11 * w11 };
                        sr = clamp_byte(
                            (rgb_src[i00] as f64 * m00
                                + rgb_src[i10] as f64 * m10
                                + rgb_src[i01] as f64 * m01
                                + rgb_src[i11] as f64 * m11)
                                / d,
                        );
                        sg = clamp_byte(
                            (rgb_src[i00 + 1] as f64 * m00
                                + rgb_src[i10 + 1] as f64 * m10
                                + rgb_src[i01 + 1] as f64 * m01
                                + rgb_src[i11 + 1] as f64 * m11)
                                / d,
                        );
                        sb = clamp_byte(
                            (rgb_src[i00 + 2] as f64 * m00
                                + rgb_src[i10 + 2] as f64 * m10
                                + rgb_src[i01 + 2] as f64 * m01
                                + rgb_src[i11 + 2] as f64 * m11)
                                / d,
                        );
                    } else {
                        sr = 0;
                        sg = 0;
                        sb = 0;
                    }
                }
                if sa > 0.0 {
                    self.blend_pixel(
                        px,
                        py,
                        sr,
                        sg,
                        sb,
                        (sa / 255.0) * alpha_scale * (cov as f64 / 255.0),
                        blend,
                        CompositeOp::SourceOver,
                    );
                }
            }
        }
        Ok(())
    }
}
