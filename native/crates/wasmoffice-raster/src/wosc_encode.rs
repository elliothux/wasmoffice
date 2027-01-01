//! Byte-for-byte WOSC v2 little-endian binary encoder.

use crate::error::RasterError;
use crate::hash::crc32_ieee;
use crate::wosc::*;

struct Writer {
    buf: Vec<u8>,
}

impl Writer {
    fn new() -> Self {
        Self {
            buf: Vec::with_capacity(256),
        }
    }
    fn u8(&mut self, v: u8) {
        self.buf.push(v);
    }
    fn bool_u8(&mut self, v: bool) {
        self.buf.push(u8::from(v));
    }
    fn u32(&mut self, v: u32) {
        self.buf.extend_from_slice(&v.to_le_bytes());
    }
    fn i32(&mut self, v: i32) {
        self.buf.extend_from_slice(&v.to_le_bytes());
    }
    fn u64(&mut self, v: u64) {
        self.buf.extend_from_slice(&v.to_le_bytes());
    }
    fn f32(&mut self, v: f32, field: &'static str) -> Result<(), RasterError> {
        if !v.is_finite() {
            return Err(RasterError::InvalidFloat(field));
        }
        self.buf.extend_from_slice(&v.to_le_bytes());
        Ok(())
    }
    fn f64(&mut self, v: f64, field: &'static str) -> Result<(), RasterError> {
        if !v.is_finite() {
            return Err(RasterError::InvalidFloat(field));
        }
        self.buf.extend_from_slice(&v.to_le_bytes());
        Ok(())
    }
    fn rect(&mut self, r: Rect, field: &'static str) -> Result<(), RasterError> {
        self.f64(r.x, field)?;
        self.f64(r.y, field)?;
        self.f64(r.w, field)?;
        self.f64(r.h, field)
    }
    fn mat2d(&mut self, m: Mat2D, field: &'static str) -> Result<(), RasterError> {
        self.f64(m.a, field)?;
        self.f64(m.b, field)?;
        self.f64(m.c, field)?;
        self.f64(m.d, field)?;
        self.f64(m.e, field)?;
        self.f64(m.f, field)
    }
    fn rgba(&mut self, c: Rgba8) {
        self.buf.extend_from_slice(&c.to_array());
    }
    fn resource_ref(&mut self, r: ResourceRef) {
        self.u64(r.id);
        self.u64(r.version);
        self.u8(r.kind as u8);
    }
    fn path_segs(&mut self, segs: &[PathSeg]) -> Result<(), RasterError> {
        if segs.len() > MAX_PATH_SEGS {
            return Err(RasterError::LimitExceeded("path_segs too large".into()));
        }
        self.u32(segs.len() as u32);
        for seg in segs {
            match *seg {
                PathSeg::Move { x, y } => {
                    self.u8(0);
                    self.f64(x, "Move.x")?;
                    self.f64(y, "Move.y")?;
                }
                PathSeg::Line { x, y } => {
                    self.u8(1);
                    self.f64(x, "Line.x")?;
                    self.f64(y, "Line.y")?;
                }
                PathSeg::Cubic {
                    x1,
                    y1,
                    x2,
                    y2,
                    x,
                    y,
                } => {
                    self.u8(2);
                    self.f64(x1, "Cubic.x1")?;
                    self.f64(y1, "Cubic.y1")?;
                    self.f64(x2, "Cubic.x2")?;
                    self.f64(y2, "Cubic.y2")?;
                    self.f64(x, "Cubic.x")?;
                    self.f64(y, "Cubic.y")?;
                }
                PathSeg::Close => self.u8(3),
            }
        }
        Ok(())
    }
    fn stops(&mut self, stops: &[GradientStop]) -> Result<(), RasterError> {
        if stops.len() > MAX_STOPS {
            return Err(RasterError::LimitExceeded("stops too large".into()));
        }
        self.u32(stops.len() as u32);
        for s in stops {
            self.f32(s.offset, "GradientStop.offset")?;
            self.rgba(s.color);
        }
        Ok(())
    }
    fn draw_op(&mut self, op: &DrawOp) -> Result<(), RasterError> {
        self.u8(op.opcode());
        match op {
            DrawOp::FillRect { rect, color } => {
                self.rect(*rect, "FillRect.rect")?;
                self.rgba(*color);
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
                self.rect(*rect, "GradientRect.rect")?;
                self.f64(*x0, "x0")?;
                self.f64(*y0, "y0")?;
                self.f64(*x1, "x1")?;
                self.f64(*y1, "y1")?;
                self.bool_u8(*has_clip_halfplane);
                self.stops(stops)?;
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
                self.rect(*rect, "RadialGradientRect.rect")?;
                self.f64(*cx0, "cx0")?;
                self.f64(*cy0, "cy0")?;
                self.f64(*r0, "r0")?;
                self.f64(*cx1, "cx1")?;
                self.f64(*cy1, "cy1")?;
                self.f64(*r1, "r1")?;
                self.stops(stops)?;
            }
            DrawOp::PatternRect {
                rect,
                img_id,
                img_ver,
                tile_w,
                tile_h,
                sample_mode,
            } => {
                self.rect(*rect, "PatternRect.rect")?;
                self.u64(*img_id);
                self.u64(*img_ver);
                self.f64(*tile_w, "tile_w")?;
                self.f64(*tile_h, "tile_h")?;
                self.u8(*sample_mode as u8);
            }
            DrawOp::StrokeRect {
                rect,
                stroke_w,
                color,
                raster_mode,
            } => {
                self.rect(*rect, "StrokeRect.rect")?;
                self.f64(*stroke_w, "stroke_w")?;
                self.rgba(*color);
                self.u8(*raster_mode as u8);
            }
            DrawOp::Glyphs {
                face_id,
                face_ver,
                font_size,
                color,
                integer_snap,
                glyphs,
            } => {
                self.u64(*face_id);
                self.u64(*face_ver);
                self.f64(*font_size, "font_size")?;
                self.rgba(*color);
                self.bool_u8(*integer_snap);
                self.u32(glyphs.len() as u32);
                for g in glyphs {
                    self.u32(g.glyph_id);
                    self.f64(g.x, "GlyphPos.x")?;
                    self.f64(g.y, "GlyphPos.y")?;
                }
            }
            DrawOp::Image {
                rect,
                img_id,
                img_ver,
                sample_mode,
            } => {
                self.rect(*rect, "Image.rect")?;
                self.u64(*img_id);
                self.u64(*img_ver);
                self.u8(*sample_mode as u8);
            }
            DrawOp::Path {
                is_stroke,
                even_odd,
                stroke_w,
                color,
                segs,
            } => {
                self.bool_u8(*is_stroke);
                self.bool_u8(*even_odd);
                self.f64(*stroke_w, "stroke_w")?;
                self.rgba(*color);
                self.path_segs(segs)?;
            }
            DrawOp::Transform(m) => self.mat2d(*m, "Transform")?,
            DrawOp::ClipRect(r) => self.rect(*r, "ClipRect")?,
            DrawOp::Style {
                fill_alpha,
                stroke_alpha,
                blend_mode,
            } => {
                self.f32(*fill_alpha, "fill_alpha")?;
                self.f32(*stroke_alpha, "stroke_alpha")?;
                self.u8(*blend_mode as u8);
            }
            DrawOp::PixelCenters(b) | DrawOp::IntegerScreenGlyphs(b) => self.bool_u8(*b),
            DrawOp::Restore => {}
            DrawOp::ClipPath { even_odd, segs } => {
                self.bool_u8(*even_odd);
                self.path_segs(segs)?;
            }
            DrawOp::Layer {
                opacity,
                blend_mode,
                clip_bounds,
            } => {
                self.f32(*opacity, "opacity")?;
                self.u8(*blend_mode as u8);
                self.rect(*clip_bounds, "clip_bounds")?;
            }
            DrawOp::Mask {
                mask_kind,
                mask_bounds,
                prims,
            } => {
                self.u8(*mask_kind as u8);
                self.rect(*mask_bounds, "mask_bounds")?;
                self.u32(prims.len() as u32);
                for prim in prims {
                    match prim {
                        MaskPrim::Rect { rect, color } => {
                            self.u8(0);
                            self.rect(*rect, "MaskPrim::Rect")?;
                            self.rgba(*color);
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
                            self.u8(1);
                            self.f64(*cx0, "cx0")?;
                            self.f64(*cy0, "cy0")?;
                            self.f64(*r0, "r0")?;
                            self.f64(*cx1, "cx1")?;
                            self.f64(*cy1, "cy1")?;
                            self.f64(*r1, "r1")?;
                            self.stops(stops)?;
                        }
                        MaskPrim::Path {
                            even_odd,
                            color,
                            segs,
                        } => {
                            self.u8(2);
                            self.bool_u8(*even_odd);
                            self.rgba(*color);
                            self.path_segs(segs)?;
                        }
                    }
                }
            }
            DrawOp::Tile {
                tile_id,
                rect,
                rx,
                ry,
                color,
            } => {
                self.u64(*tile_id);
                self.rect(*rect, "Tile.rect")?;
                self.u32(*rx);
                self.u32(*ry);
                self.rgba(*color);
            }
            DrawOp::ChartTile {
                chart_id,
                rect,
                bars,
            } => {
                self.u64(*chart_id);
                self.rect(*rect, "ChartTile.rect")?;
                self.u32(bars.len() as u32);
                for b in bars {
                    self.rect(b.rect, "ChartBar.rect")?;
                    self.rgba(b.color);
                }
            }
            DrawOp::OutlinedPath {
                stroke_w,
                fill,
                stroke,
                even_odd,
                segs,
            } => {
                self.f64(*stroke_w, "stroke_w")?;
                self.rgba(*fill);
                self.rgba(*stroke);
                self.bool_u8(*even_odd);
                self.path_segs(segs)?;
            }
            DrawOp::DashedPath {
                stroke_w,
                color,
                dash_offset,
                dashes,
                segs,
            } => {
                self.f64(*stroke_w, "stroke_w")?;
                self.rgba(*color);
                self.f64(*dash_offset, "dash_offset")?;
                self.u32(dashes.len() as u32);
                for d in dashes {
                    self.f64(*d, "dash")?;
                }
                self.path_segs(segs)?;
            }
            DrawOp::RectangleDashedPath {
                rect,
                stroke_w,
                color,
                dash_offset,
                dashes,
            } => {
                self.rect(*rect, "RectangleDashedPath.rect")?;
                self.f64(*stroke_w, "stroke_w")?;
                self.rgba(*color);
                self.f64(*dash_offset, "dash_offset")?;
                self.u32(dashes.len() as u32);
                for d in dashes {
                    self.f64(*d, "dash")?;
                }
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
                self.f64(*x0, "x0")?;
                self.f64(*y0, "y0")?;
                self.f64(*x1, "x1")?;
                self.f64(*y1, "y1")?;
                self.f64(*thickness, "thickness")?;
                self.rgba(*color);
                self.bool_u8(*integer_snap);
            }
            DrawOp::ImageRow {
                x,
                y,
                item_w,
                item_h,
                gap,
                images,
            } => {
                self.f64(*x, "x")?;
                self.f64(*y, "y")?;
                self.f64(*item_w, "item_w")?;
                self.f64(*item_h, "item_h")?;
                self.f64(*gap, "gap")?;
                self.u32(images.len() as u32);
                for &(id, ver) in images {
                    self.u64(id);
                    self.u64(ver);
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
                self.f64(*x, "x")?;
                self.f64(*y, "y")?;
                self.f64(*w, "w")?;
                self.f64(*h, "h")?;
                self.f64(*border_w, "border_w")?;
                self.rgba(*border_rgba);
                self.u64(*img_id);
                self.u64(*img_ver);
                self.u8(*sample_mode as u8);
            }
            DrawOp::BitmapGlyph {
                rect,
                img_id,
                img_ver,
                color,
                integer_snap,
            } => {
                self.rect(*rect, "BitmapGlyph.rect")?;
                self.u64(*img_id);
                self.u64(*img_ver);
                self.rgba(*color);
                self.bool_u8(*integer_snap);
            }
        }
        Ok(())
    }
    fn draw_node(&mut self, n: &DrawNode) -> Result<(), RasterError> {
        self.u64(n.id);
        self.u64(n.region_id);
        self.u32(n.spatial_id);
        self.u32(n.clip_id);
        self.u32(n.style_id);
        self.i32(n.z_order);
        self.rect(n.bounds, "DrawNode.bounds")?;
        self.u32(n.resource_refs.len() as u32);
        for &r in &n.resource_refs {
            self.resource_ref(r);
        }
        self.draw_op(&n.op)
    }
}

/// Encode a `SceneFrame` into the frozen WOSC v2 little-endian binary wire format.
pub fn encode_wosc_frame(frame: &SceneFrame) -> Result<Vec<u8>, RasterError> {
    let mut pw = Writer::new();
    let req = frame.required_resources();
    pw.u32(req.len() as u32);
    for &r in req {
        pw.resource_ref(r);
    }
    let ops = frame.ops();
    pw.u32(ops.len() as u32);
    for op in ops {
        match op {
            SceneDeltaOp::SetViewport(vp) => {
                pw.u8(1);
                pw.f64(vp.scroll_x, "scroll_x")?;
                pw.f64(vp.scroll_y, "scroll_y")?;
                pw.f64(vp.width, "width")?;
                pw.f64(vp.height, "height")?;
                pw.f64(vp.zoom, "zoom")?;
                pw.f64(vp.prefetch_margin, "prefetch_margin")?;
            }
            SceneDeltaOp::UpsertSpatial { spatial_id, matrix } => {
                pw.u8(2);
                pw.u32(*spatial_id);
                pw.mat2d(*matrix, "matrix")?;
            }
            SceneDeltaOp::RemoveSpatial(id) => {
                pw.u8(3);
                pw.u32(*id);
            }
            SceneDeltaOp::UpsertClip { clip_id, clip } => {
                pw.u8(4);
                pw.u32(*clip_id);
                match clip {
                    ClipSpec::Rect(r) => {
                        pw.u8(0);
                        pw.rect(*r, "ClipSpec::Rect")?;
                    }
                    ClipSpec::Path { even_odd, segs } => {
                        pw.u8(1);
                        pw.bool_u8(*even_odd);
                        pw.path_segs(segs)?;
                    }
                    ClipSpec::GradientHalfPlane {
                        x0,
                        y0,
                        x1,
                        y1,
                        keep_positive,
                    } => {
                        pw.u8(2);
                        pw.f64(*x0, "x0")?;
                        pw.f64(*y0, "y0")?;
                        pw.f64(*x1, "x1")?;
                        pw.f64(*y1, "y1")?;
                        pw.bool_u8(*keep_positive);
                    }
                }
            }
            SceneDeltaOp::RemoveClip(id) => {
                pw.u8(5);
                pw.u32(*id);
            }
            SceneDeltaOp::UpsertStyle { style_id, style } => {
                pw.u8(6);
                pw.u32(*style_id);
                pw.f32(style.fill_alpha, "fill_alpha")?;
                pw.f32(style.stroke_alpha, "stroke_alpha")?;
                pw.u8(style.blend_mode as u8);
                pw.f64(style.line_width, "line_width")?;
                pw.f64(style.miter_limit, "miter_limit")?;
                pw.u8(style.cap);
                pw.u8(style.join);
            }
            SceneDeltaOp::RemoveStyle(id) => {
                pw.u8(7);
                pw.u32(*id);
            }
            SceneDeltaOp::InsertNode(n) => {
                pw.u8(8);
                pw.draw_node(n)?;
            }
            SceneDeltaOp::UpdateNode(n) => {
                pw.u8(9);
                pw.draw_node(n)?;
            }
            SceneDeltaOp::RemoveNode(id) => {
                pw.u8(10);
                pw.u64(*id);
            }
            SceneDeltaOp::EvictRegion(id) => {
                pw.u8(11);
                pw.u64(*id);
            }
            SceneDeltaOp::UpdateOverlay(items) => {
                pw.u8(12);
                pw.u32(items.len() as u32);
                for it in items {
                    pw.u8(it.kind as u8);
                    pw.rect(it.rect, "OverlayItem.rect")?;
                    pw.rgba(it.color);
                }
            }
        }
    }

    let crc = crc32_ieee(&pw.buf);
    let payload_len = u32::try_from(pw.buf.len())
        .map_err(|_| RasterError::LimitExceeded("payload > u32::MAX".into()))?;
    let (frame_kind, base_gen, target_gen, doc_ver) = match frame {
        SceneFrame::Reset {
            generation,
            doc_version,
            ..
        } => (0u32, 0u64, *generation, *doc_version),
        SceneFrame::Delta {
            base_generation,
            target_generation,
            doc_version,
            ..
        } => (1u32, *base_generation, *target_generation, *doc_version),
    };

    let mut out = Vec::with_capacity(WOSC_HEADER_LEN + pw.buf.len());
    out.extend_from_slice(&WOSC_MAGIC.to_le_bytes());
    out.extend_from_slice(&WOSC_VERSION.to_le_bytes());
    out.extend_from_slice(&frame_kind.to_le_bytes());
    out.extend_from_slice(&base_gen.to_le_bytes());
    out.extend_from_slice(&target_gen.to_le_bytes());
    out.extend_from_slice(&doc_ver.to_le_bytes());
    out.extend_from_slice(&payload_len.to_le_bytes());
    out.extend_from_slice(&crc.to_le_bytes());
    out.extend_from_slice(&pw.buf);
    Ok(out)
}
