//! Byte-for-byte WOSC v2 little-endian binary encoder and strict validator/decoder.

use crate::error::RasterError;
use crate::hash::crc32_ieee;
use crate::wosc::*;

struct Reader<'a> {
    buf: &'a [u8],
    pos: usize,
}

impl<'a> Reader<'a> {
    fn new(buf: &'a [u8]) -> Self {
        Self { buf, pos: 0 }
    }

    fn remaining(&self) -> usize {
        self.buf.len().saturating_sub(self.pos)
    }

    fn take(&mut self, n: usize) -> Result<&'a [u8], RasterError> {
        let rem = self.remaining();
        if rem < n {
            return Err(RasterError::Truncated {
                need: n,
                remaining: rem,
            });
        }
        let s = &self.buf[self.pos..self.pos + n];
        self.pos += n;
        Ok(s)
    }

    fn u8(&mut self) -> Result<u8, RasterError> {
        Ok(self.take(1)?[0])
    }

    fn bool_u8(&mut self, field: &'static str) -> Result<bool, RasterError> {
        match self.u8()? {
            0 => Ok(false),
            1 => Ok(true),
            v => Err(RasterError::InvalidEnum { field, value: v }),
        }
    }

    fn u32(&mut self) -> Result<u32, RasterError> {
        let b = self.take(4)?;
        Ok(u32::from_le_bytes([b[0], b[1], b[2], b[3]]))
    }

    fn i32(&mut self) -> Result<i32, RasterError> {
        let b = self.take(4)?;
        Ok(i32::from_le_bytes([b[0], b[1], b[2], b[3]]))
    }

    fn u64(&mut self) -> Result<u64, RasterError> {
        let b = self.take(8)?;
        Ok(u64::from_le_bytes([
            b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7],
        ]))
    }

    fn f32(&mut self, field: &'static str) -> Result<f32, RasterError> {
        let b = self.take(4)?;
        let v = f32::from_le_bytes([b[0], b[1], b[2], b[3]]);
        if !v.is_finite() {
            return Err(RasterError::InvalidFloat(field));
        }
        Ok(v)
    }

    fn f64(&mut self, field: &'static str) -> Result<f64, RasterError> {
        let b = self.take(8)?;
        let v = f64::from_le_bytes([b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7]]);
        if !v.is_finite() {
            return Err(RasterError::InvalidFloat(field));
        }
        Ok(v)
    }

    fn count(&mut self, max: usize, label: &'static str) -> Result<usize, RasterError> {
        let c = self.u32()? as usize;
        if c > max {
            return Err(RasterError::LimitExceeded(format!("{label}: {c} > {max}")));
        }
        Ok(c)
    }

    fn rect(&mut self, field: &'static str) -> Result<Rect, RasterError> {
        Ok(Rect::new(
            self.f64(field)?,
            self.f64(field)?,
            self.f64(field)?,
            self.f64(field)?,
        ))
    }

    fn mat2d(&mut self, field: &'static str) -> Result<Mat2D, RasterError> {
        Ok(Mat2D {
            a: self.f64(field)?,
            b: self.f64(field)?,
            c: self.f64(field)?,
            d: self.f64(field)?,
            e: self.f64(field)?,
            f: self.f64(field)?,
        })
    }

    fn rgba(&mut self) -> Result<Rgba8, RasterError> {
        let b = self.take(4)?;
        Ok(Rgba8::new(b[0], b[1], b[2], b[3]))
    }

    fn resource_ref(&mut self) -> Result<ResourceRef, RasterError> {
        let id = self.u64()?;
        let version = self.u64()?;
        let kind = match self.u8()? {
            0 => ResourceKind::FontFace,
            1 => ResourceKind::GlyphOutline,
            2 => ResourceKind::Image,
            v => {
                return Err(RasterError::InvalidEnum {
                    field: "ResourceKind",
                    value: v,
                });
            }
        };
        Ok(ResourceRef { id, version, kind })
    }

    fn blend_mode(&mut self) -> Result<BlendMode, RasterError> {
        match self.u8()? {
            0 => Ok(BlendMode::Normal),
            1 => Ok(BlendMode::Multiply),
            2 => Ok(BlendMode::Difference),
            3 => Ok(BlendMode::Overlay),
            4 => Ok(BlendMode::Darken),
            5 => Ok(BlendMode::SoftLight),
            6 => Ok(BlendMode::Color),
            v => Err(RasterError::InvalidEnum {
                field: "BlendMode",
                value: v,
            }),
        }
    }

    fn sample_mode(&mut self) -> Result<SampleMode, RasterError> {
        match self.u8()? {
            0 => Ok(SampleMode::Auto),
            1 => Ok(SampleMode::Nearest),
            2 => Ok(SampleMode::Linear),
            v => Err(RasterError::InvalidEnum {
                field: "SampleMode",
                value: v,
            }),
        }
    }

    fn raster_mode(&mut self) -> Result<RasterMode, RasterError> {
        match self.u8()? {
            0 => Ok(RasterMode::Integer),
            1 => Ok(RasterMode::Fractional),
            2 => Ok(RasterMode::Coverage),
            v => Err(RasterError::InvalidEnum {
                field: "RasterMode",
                value: v,
            }),
        }
    }

    fn mask_kind(&mut self) -> Result<MaskKind, RasterError> {
        match self.u8()? {
            0 => Ok(MaskKind::Alpha),
            1 => Ok(MaskKind::Luminosity),
            v => Err(RasterError::InvalidEnum {
                field: "MaskKind",
                value: v,
            }),
        }
    }

    fn path_segs(&mut self) -> Result<Vec<PathSeg>, RasterError> {
        let count = self.count(MAX_PATH_SEGS, "path_segs")?;
        let mut segs = Vec::with_capacity(count.min(256));
        for _ in 0..count {
            let tag = self.u8()?;
            let seg = match tag {
                0 => PathSeg::Move {
                    x: self.f64("PathSeg::Move")?,
                    y: self.f64("PathSeg::Move")?,
                },
                1 => PathSeg::Line {
                    x: self.f64("PathSeg::Line")?,
                    y: self.f64("PathSeg::Line")?,
                },
                2 => PathSeg::Cubic {
                    x1: self.f64("PathSeg::Cubic")?,
                    y1: self.f64("PathSeg::Cubic")?,
                    x2: self.f64("PathSeg::Cubic")?,
                    y2: self.f64("PathSeg::Cubic")?,
                    x: self.f64("PathSeg::Cubic")?,
                    y: self.f64("PathSeg::Cubic")?,
                },
                3 => PathSeg::Close,
                v => {
                    return Err(RasterError::InvalidEnum {
                        field: "PathSeg",
                        value: v,
                    });
                }
            };
            segs.push(seg);
        }
        Ok(segs)
    }

    fn stops(&mut self) -> Result<Vec<GradientStop>, RasterError> {
        let count = self.count(MAX_STOPS, "gradient_stops")?;
        let mut out = Vec::with_capacity(count.min(64));
        for _ in 0..count {
            let offset = self.f32("GradientStop.offset")?;
            let color = self.rgba()?;
            out.push(GradientStop { offset, color });
        }
        Ok(out)
    }

    fn draw_op(&mut self) -> Result<DrawOp, RasterError> {
        let code = self.u8()?;
        match code {
            0 => Ok(DrawOp::FillRect {
                rect: self.rect("FillRect.rect")?,
                color: self.rgba()?,
            }),
            1 => Ok(DrawOp::GradientRect {
                rect: self.rect("GradientRect.rect")?,
                x0: self.f64("GradientRect.x0")?,
                y0: self.f64("GradientRect.y0")?,
                x1: self.f64("GradientRect.x1")?,
                y1: self.f64("GradientRect.y1")?,
                has_clip_halfplane: self.bool_u8("GradientRect.has_clip_halfplane")?,
                stops: self.stops()?,
            }),
            2 => Ok(DrawOp::RadialGradientRect {
                rect: self.rect("RadialGradientRect.rect")?,
                cx0: self.f64("RadialGradientRect.cx0")?,
                cy0: self.f64("RadialGradientRect.cy0")?,
                r0: self.f64("RadialGradientRect.r0")?,
                cx1: self.f64("RadialGradientRect.cx1")?,
                cy1: self.f64("RadialGradientRect.cy1")?,
                r1: self.f64("RadialGradientRect.r1")?,
                stops: self.stops()?,
            }),
            3 => Ok(DrawOp::PatternRect {
                rect: self.rect("PatternRect.rect")?,
                img_id: self.u64()?,
                img_ver: self.u64()?,
                tile_w: self.f64("PatternRect.tile_w")?,
                tile_h: self.f64("PatternRect.tile_h")?,
                sample_mode: self.sample_mode()?,
            }),
            4 => Ok(DrawOp::StrokeRect {
                rect: self.rect("StrokeRect.rect")?,
                stroke_w: self.f64("StrokeRect.stroke_w")?,
                color: self.rgba()?,
                raster_mode: self.raster_mode()?,
            }),
            5 => {
                let face_id = self.u64()?;
                let face_ver = self.u64()?;
                let font_size = self.f64("Glyphs.font_size")?;
                let color = self.rgba()?;
                let integer_snap = self.bool_u8("Glyphs.integer_snap")?;
                let count = self.count(MAX_GLYPHS_PER_OP, "glyphs")?;
                let mut glyphs = Vec::with_capacity(count.min(256));
                for _ in 0..count {
                    glyphs.push(GlyphPos {
                        glyph_id: self.u32()?,
                        x: self.f64("GlyphPos.x")?,
                        y: self.f64("GlyphPos.y")?,
                    });
                }
                Ok(DrawOp::Glyphs {
                    face_id,
                    face_ver,
                    font_size,
                    color,
                    integer_snap,
                    glyphs,
                })
            }
            6 => Ok(DrawOp::Image {
                rect: self.rect("Image.rect")?,
                img_id: self.u64()?,
                img_ver: self.u64()?,
                sample_mode: self.sample_mode()?,
            }),
            7 => Ok(DrawOp::Path {
                is_stroke: self.bool_u8("Path.is_stroke")?,
                even_odd: self.bool_u8("Path.even_odd")?,
                stroke_w: self.f64("Path.stroke_w")?,
                color: self.rgba()?,
                segs: self.path_segs()?,
            }),
            8 => Ok(DrawOp::Transform(self.mat2d("Transform")?)),
            9 => Ok(DrawOp::ClipRect(self.rect("ClipRect")?)),
            10 => Ok(DrawOp::Style {
                fill_alpha: self.f32("Style.fill_alpha")?,
                stroke_alpha: self.f32("Style.stroke_alpha")?,
                blend_mode: self.blend_mode()?,
            }),
            11 => Ok(DrawOp::PixelCenters(self.bool_u8("PixelCenters")?)),
            12 => Ok(DrawOp::IntegerScreenGlyphs(
                self.bool_u8("IntegerScreenGlyphs")?,
            )),
            13 => Ok(DrawOp::Restore),
            14 => Err(RasterError::InvalidOpcode(14)),
            15 => Ok(DrawOp::ClipPath {
                even_odd: self.bool_u8("ClipPath.even_odd")?,
                segs: self.path_segs()?,
            }),
            16 => Ok(DrawOp::Layer {
                opacity: self.f32("Layer.opacity")?,
                blend_mode: self.blend_mode()?,
                clip_bounds: self.rect("Layer.clip_bounds")?,
            }),
            17 => {
                let mask_kind = self.mask_kind()?;
                let mask_bounds = self.rect("Mask.mask_bounds")?;
                let count = self.count(MAX_MASK_PRIMS, "mask_prims")?;
                let mut prims = Vec::with_capacity(count.min(32));
                for _ in 0..count {
                    let prim = match self.u8()? {
                        0 => MaskPrim::Rect {
                            rect: self.rect("MaskPrim::Rect")?,
                            color: self.rgba()?,
                        },
                        1 => MaskPrim::Radial {
                            cx0: self.f64("MaskPrim::Radial.cx0")?,
                            cy0: self.f64("MaskPrim::Radial.cy0")?,
                            r0: self.f64("MaskPrim::Radial.r0")?,
                            cx1: self.f64("MaskPrim::Radial.cx1")?,
                            cy1: self.f64("MaskPrim::Radial.cy1")?,
                            r1: self.f64("MaskPrim::Radial.r1")?,
                            stops: self.stops()?,
                        },
                        2 => MaskPrim::Path {
                            even_odd: self.bool_u8("MaskPrim::Path.even_odd")?,
                            color: self.rgba()?,
                            segs: self.path_segs()?,
                        },
                        v => {
                            return Err(RasterError::InvalidEnum {
                                field: "MaskPrim",
                                value: v,
                            });
                        }
                    };
                    prims.push(prim);
                }
                Ok(DrawOp::Mask {
                    mask_kind,
                    mask_bounds,
                    prims,
                })
            }
            18 => {
                let tile_id = self.u64()?;
                let rect = self.rect("Tile.rect")?;
                let rx = self.u32()?;
                let ry = self.u32()?;
                if u64::from(rx).saturating_mul(u64::from(ry)) > u64::from(MAX_TILE_REPS) {
                    return Err(RasterError::LimitExceeded(format!(
                        "tile repetitions {rx}x{ry} exceed {MAX_TILE_REPS}"
                    )));
                }
                let color = self.rgba()?;
                Ok(DrawOp::Tile {
                    tile_id,
                    rect,
                    rx,
                    ry,
                    color,
                })
            }
            19 => {
                let chart_id = self.u64()?;
                let rect = self.rect("ChartTile.rect")?;
                let count = self.count(MAX_CHART_BARS, "chart_bars")?;
                let mut bars = Vec::with_capacity(count.min(64));
                for _ in 0..count {
                    bars.push(ChartBar {
                        rect: self.rect("ChartBar.rect")?,
                        color: self.rgba()?,
                    });
                }
                Ok(DrawOp::ChartTile {
                    chart_id,
                    rect,
                    bars,
                })
            }
            20 => Ok(DrawOp::OutlinedPath {
                stroke_w: self.f64("OutlinedPath.stroke_w")?,
                fill: self.rgba()?,
                stroke: self.rgba()?,
                even_odd: self.bool_u8("OutlinedPath.even_odd")?,
                segs: self.path_segs()?,
            }),
            21 => {
                let stroke_w = self.f64("DashedPath.stroke_w")?;
                let color = self.rgba()?;
                let dash_offset = self.f64("DashedPath.dash_offset")?;
                let dcount = self.count(MAX_DASHES, "dashes")?;
                let mut dashes = Vec::with_capacity(dcount.min(32));
                for _ in 0..dcount {
                    dashes.push(self.f64("DashedPath.dash")?);
                }
                let segs = self.path_segs()?;
                Ok(DrawOp::DashedPath {
                    stroke_w,
                    color,
                    dash_offset,
                    dashes,
                    segs,
                })
            }
            22 => {
                let rect = self.rect("RectangleDashedPath.rect")?;
                let stroke_w = self.f64("RectangleDashedPath.stroke_w")?;
                let color = self.rgba()?;
                let dash_offset = self.f64("RectangleDashedPath.dash_offset")?;
                let dcount = self.count(MAX_DASHES, "rect_dashes")?;
                let mut dashes = Vec::with_capacity(dcount.min(32));
                for _ in 0..dcount {
                    dashes.push(self.f64("RectangleDashedPath.dash")?);
                }
                Ok(DrawOp::RectangleDashedPath {
                    rect,
                    stroke_w,
                    color,
                    dash_offset,
                    dashes,
                })
            }
            23 => Ok(DrawOp::TextRule {
                x0: self.f64("TextRule.x0")?,
                y0: self.f64("TextRule.y0")?,
                x1: self.f64("TextRule.x1")?,
                y1: self.f64("TextRule.y1")?,
                thickness: self.f64("TextRule.thickness")?,
                color: self.rgba()?,
                integer_snap: self.bool_u8("TextRule.integer_snap")?,
            }),
            24 => {
                let x = self.f64("ImageRow.x")?;
                let y = self.f64("ImageRow.y")?;
                let item_w = self.f64("ImageRow.item_w")?;
                let item_h = self.f64("ImageRow.item_h")?;
                let gap = self.f64("ImageRow.gap")?;
                let count = self.count(MAX_IMAGE_ROW, "image_row")?;
                let mut images = Vec::with_capacity(count.min(64));
                for _ in 0..count {
                    images.push((self.u64()?, self.u64()?));
                }
                Ok(DrawOp::ImageRow {
                    x,
                    y,
                    item_w,
                    item_h,
                    gap,
                    images,
                })
            }
            25 => Ok(DrawOp::ImageFrame {
                x: self.f64("ImageFrame.x")?,
                y: self.f64("ImageFrame.y")?,
                w: self.f64("ImageFrame.w")?,
                h: self.f64("ImageFrame.h")?,
                border_w: self.f64("ImageFrame.border_w")?,
                border_rgba: self.rgba()?,
                img_id: self.u64()?,
                img_ver: self.u64()?,
                sample_mode: self.sample_mode()?,
            }),
            26 => Ok(DrawOp::BitmapGlyph {
                rect: self.rect("BitmapGlyph.rect")?,
                img_id: self.u64()?,
                img_ver: self.u64()?,
                color: self.rgba()?,
                integer_snap: self.bool_u8("BitmapGlyph.integer_snap")?,
            }),
            other => Err(RasterError::InvalidOpcode(other)),
        }
    }

    fn draw_node(&mut self) -> Result<DrawNode, RasterError> {
        let id = self.u64()?;
        let region_id = self.u64()?;
        let spatial_id = self.u32()?;
        let clip_id = self.u32()?;
        let style_id = self.u32()?;
        let z_order = self.i32()?;
        let bounds = self.rect("DrawNode.bounds")?;
        let rcount = self.count(MAX_NODE_RESOURCES, "node_resources")?;
        let mut resource_refs = Vec::with_capacity(rcount.min(16));
        for _ in 0..rcount {
            resource_refs.push(self.resource_ref()?);
        }
        let op = self.draw_op()?;
        Ok(DrawNode {
            id,
            region_id,
            spatial_id,
            clip_id,
            style_id,
            z_order,
            bounds,
            resource_refs,
            op,
        })
    }

    fn delta_op(&mut self) -> Result<SceneDeltaOp, RasterError> {
        let tag = self.u8()?;
        match tag {
            1 => Ok(SceneDeltaOp::SetViewport(ViewportSpec {
                scroll_x: self.f64("Viewport.scroll_x")?,
                scroll_y: self.f64("Viewport.scroll_y")?,
                width: self.f64("Viewport.width")?,
                height: self.f64("Viewport.height")?,
                zoom: self.f64("Viewport.zoom")?,
                prefetch_margin: self.f64("Viewport.prefetch_margin")?,
            })),
            2 => Ok(SceneDeltaOp::UpsertSpatial {
                spatial_id: self.u32()?,
                matrix: self.mat2d("UpsertSpatial.matrix")?,
            }),
            3 => Ok(SceneDeltaOp::RemoveSpatial(self.u32()?)),
            4 => {
                let clip_id = self.u32()?;
                let clip = match self.u8()? {
                    0 => ClipSpec::Rect(self.rect("ClipSpec::Rect")?),
                    1 => ClipSpec::Path {
                        even_odd: self.bool_u8("ClipSpec::Path.even_odd")?,
                        segs: self.path_segs()?,
                    },
                    2 => ClipSpec::GradientHalfPlane {
                        x0: self.f64("ClipSpec::GradientHalfPlane.x0")?,
                        y0: self.f64("ClipSpec::GradientHalfPlane.y0")?,
                        x1: self.f64("ClipSpec::GradientHalfPlane.x1")?,
                        y1: self.f64("ClipSpec::GradientHalfPlane.y1")?,
                        keep_positive: self.bool_u8("ClipSpec::GradientHalfPlane.keep_positive")?,
                    },
                    v => {
                        return Err(RasterError::InvalidEnum {
                            field: "ClipSpec",
                            value: v,
                        });
                    }
                };
                Ok(SceneDeltaOp::UpsertClip { clip_id, clip })
            }
            5 => Ok(SceneDeltaOp::RemoveClip(self.u32()?)),
            6 => {
                let style_id = self.u32()?;
                let fill_alpha = self.f32("StyleSpec.fill_alpha")?;
                let stroke_alpha = self.f32("StyleSpec.stroke_alpha")?;
                let blend_mode = self.blend_mode()?;
                let line_width = self.f64("StyleSpec.line_width")?;
                let miter_limit = self.f64("StyleSpec.miter_limit")?;
                let cap = self.u8()?;
                if cap > 2 {
                    return Err(RasterError::InvalidEnum {
                        field: "StyleSpec.cap",
                        value: cap,
                    });
                }
                let join = self.u8()?;
                if join > 2 {
                    return Err(RasterError::InvalidEnum {
                        field: "StyleSpec.join",
                        value: join,
                    });
                }
                Ok(SceneDeltaOp::UpsertStyle {
                    style_id,
                    style: StyleSpec {
                        fill_alpha,
                        stroke_alpha,
                        blend_mode,
                        line_width,
                        miter_limit,
                        cap,
                        join,
                    },
                })
            }
            7 => Ok(SceneDeltaOp::RemoveStyle(self.u32()?)),
            8 => Ok(SceneDeltaOp::InsertNode(self.draw_node()?)),
            9 => Ok(SceneDeltaOp::UpdateNode(self.draw_node()?)),
            10 => Ok(SceneDeltaOp::RemoveNode(self.u64()?)),
            11 => Ok(SceneDeltaOp::EvictRegion(self.u64()?)),
            12 => {
                let count = self.count(MAX_OVERLAYS, "overlays")?;
                let mut items = Vec::with_capacity(count.min(32));
                for _ in 0..count {
                    let kind = match self.u8()? {
                        0 => OverlayKind::Caret,
                        1 => OverlayKind::Selection,
                        2 => OverlayKind::DragGuide,
                        v => {
                            return Err(RasterError::InvalidEnum {
                                field: "OverlayKind",
                                value: v,
                            });
                        }
                    };
                    items.push(OverlayItem {
                        kind,
                        rect: self.rect("OverlayItem.rect")?,
                        color: self.rgba()?,
                    });
                }
                Ok(SceneDeltaOp::UpdateOverlay(items))
            }
            other => Err(RasterError::InvalidDeltaOp(other)),
        }
    }
}

/// Strictly decode a WOSC v2 binary frame.
pub fn decode_wosc_frame(bytes: &[u8]) -> Result<SceneFrame, RasterError> {
    if bytes.len() < WOSC_HEADER_LEN {
        return Err(RasterError::Truncated {
            need: WOSC_HEADER_LEN,
            remaining: bytes.len(),
        });
    }
    let mut hr = Reader::new(&bytes[..WOSC_HEADER_LEN]);
    let magic = hr.u32()?;
    if magic != WOSC_MAGIC {
        return Err(RasterError::InvalidHeader(format!(
            "bad magic 0x{magic:08x}, expected 0x{WOSC_MAGIC:08x}"
        )));
    }
    let version = hr.u32()?;
    if version != WOSC_VERSION {
        return Err(RasterError::InvalidHeader(format!(
            "unsupported version {version}, expected {WOSC_VERSION}"
        )));
    }
    let frame_kind = hr.u32()?;
    let base_generation = hr.u64()?;
    let target_generation = hr.u64()?;
    let doc_version = hr.u64()?;
    let payload_len = hr.u32()? as usize;
    let expected_crc = hr.u32()?;

    let expected_total = WOSC_HEADER_LEN
        .checked_add(payload_len)
        .ok_or_else(|| RasterError::InvalidLength("payload_len overflow".into()))?;
    if bytes.len() != expected_total {
        return Err(RasterError::InvalidLength(format!(
            "frame length mismatch: header declares {expected_total}, got {}",
            bytes.len()
        )));
    }
    let payload = &bytes[WOSC_HEADER_LEN..expected_total];
    let actual_crc = crc32_ieee(payload);
    if actual_crc != expected_crc {
        return Err(RasterError::InvalidCrc {
            expected: expected_crc,
            actual: actual_crc,
        });
    }

    let mut pr = Reader::new(payload);
    let rcount = pr.count(MAX_RESOURCES_PER_FRAME, "required_resources")?;
    let mut required_resources = Vec::with_capacity(rcount.min(64));
    for _ in 0..rcount {
        required_resources.push(pr.resource_ref()?);
    }
    let op_count = pr.count(MAX_OPS_PER_FRAME, "ops")?;
    let mut ops = Vec::with_capacity(op_count.min(256));
    for _ in 0..op_count {
        ops.push(pr.delta_op()?);
    }
    if pr.remaining() != 0 {
        return Err(RasterError::TrailingBytes(pr.remaining()));
    }

    match frame_kind {
        0 => {
            if base_generation != 0 {
                return Err(RasterError::InvalidHeader(format!(
                    "Reset frame must have base_generation=0, got {base_generation}"
                )));
            }
            Ok(SceneFrame::Reset {
                generation: target_generation,
                doc_version,
                required_resources,
                ops,
            })
        }
        1 => Ok(SceneFrame::Delta {
            base_generation,
            target_generation,
            doc_version,
            required_resources,
            ops,
        }),
        other => Err(RasterError::InvalidHeader(format!(
            "invalid frame_kind {other}"
        ))),
    }
}

