//! Strict ODC2 command stream cursor and scene decoder.
//!
//! Validates magic header, table monotonicity, node directory spans, UTF-8 string
//! pool, nested byte spans, finite floating-point coordinates, array counts,
//! recursion depth, and reports exact byte offsets on `InvalidScene` and
//! `UnsupportedOpcode`.

pub use crate::cursor_index::parse_scene_index;
pub use crate::cursor_types::*;

use crate::cursor_index::read_i32;
use crate::cursor_index::read_u64;
use crate::error::RasterError;
use crate::opcodes::*;

/// Cursor over a command stream slice with absolute byte-offset tracking.
pub struct SceneCursor<'a> {
    data: &'a [u8],
    offset: usize,
    abs_base: usize,
    wide: bool,
    strings: &'a [String],
    target: &'a str,
    layer_depth: usize,
    chart_depth: usize,
}

impl<'a> SceneCursor<'a> {
    pub fn new(
        data: &'a [u8],
        abs_base: usize,
        wide: bool,
        strings: &'a [String],
        target: &'a str,
    ) -> Self {
        Self {
            data,
            offset: 0,
            abs_base,
            wide,
            strings,
            target,
            layer_depth: 0,
            chart_depth: 0,
        }
    }

    fn abs_offset(&self) -> isize {
        (self.abs_base + self.offset) as isize
    }

    fn remaining(&self) -> usize {
        self.data.len().saturating_sub(self.offset)
    }

    fn err(&self, msg: impl Into<String>) -> RasterError {
        RasterError::invalid_scene(msg, self.target, self.abs_offset())
    }

    fn int(&mut self) -> Result<i32, RasterError> {
        let v = read_i32(self.data, self.offset, self.target).map_err(|_| {
            self.err("unexpected EOF reading i32")
        })?;
        self.offset += 4;
        Ok(v)
    }

    fn number(&mut self) -> Result<f64, RasterError> {
        let start = self.offset;
        let value = if self.wide {
            let bits = read_u64(self.data, start, self.target)
                .map_err(|_| self.err("unexpected EOF reading f64"))?;
            self.offset += 8;
            f64::from_bits(bits)
        } else {
            let slice = self
                .data
                .get(start..start.saturating_add(4))
                .ok_or_else(|| self.err("unexpected EOF reading f32"))?;
            self.offset += 4;
            let bits = u32::from_le_bytes([slice[0], slice[1], slice[2], slice[3]]);
            f32::from_bits(bits) as f64
        };
        if !value.is_finite() {
            return Err(RasterError::invalid_scene(
                "non-finite number in scene command",
                self.target,
                (self.abs_base + start) as isize,
            ));
        }
        Ok(value + 0.0)
    }

    fn bool(&mut self) -> Result<bool, RasterError> {
        Ok(self.int()? != 0)
    }

    fn string(&mut self) -> Result<String, RasterError> {
        let start = self.offset;
        let idx = self.int()?;
        if idx < 0 {
            return Err(RasterError::invalid_scene(
                format!("negative scene string reference {idx}"),
                self.target,
                (self.abs_base + start) as isize,
            ));
        }
        self.strings
            .get(idx as usize)
            .cloned()
            .ok_or_else(|| {
                RasterError::invalid_scene(
                    format!("scene string reference {idx} out of bounds"),
                    self.target,
                    (self.abs_base + start) as isize,
                )
            })
    }

    fn bytes(&mut self) -> Result<Vec<u8>, RasterError> {
        let count_i32 = self.int()?;
        if count_i32 < 0 || (count_i32 as usize) > self.remaining() {
            return Err(self.err("invalid scene byte count"));
        }
        let count = count_i32 as usize;
        let slice = &self.data[self.offset..self.offset + count];
        self.offset += count;
        Ok(slice.to_vec())
    }

    fn count(&mut self, min_item_bytes: usize) -> Result<usize, RasterError> {
        let c = self.int()?;
        if c < 0 {
            return Err(self.err("negative scene array count"));
        }
        let count = c as usize;
        if min_item_bytes > 0 && count > self.remaining() / min_item_bytes {
            return Err(self.err("scene array count exceeds remaining bytes"));
        }
        Ok(count)
    }

    fn rect(&mut self) -> Result<SceneRect, RasterError> {
        Ok(SceneRect {
            x: self.number()?,
            y: self.number()?,
            width: self.number()?,
            height: self.number()?,
        })
    }

    fn bounds(&mut self) -> Result<[f64; 4], RasterError> {
        Ok([self.number()?, self.number()?, self.number()?, self.number()?])
    }

    fn matrix(&mut self) -> Result<SceneMatrix, RasterError> {
        Ok(SceneMatrix {
            a: self.number()?,
            b: self.number()?,
            c: self.number()?,
            d: self.number()?,
            e: self.number()?,
            f: self.number()?,
        })
    }

    fn path(&mut self) -> Result<Vec<PathSegment>, RasterError> {
        let num_bytes = if self.wide { 8 } else { 4 };
        let count = self.count(4)?;
        let mut out = Vec::with_capacity(count);
        for _ in 0..count {
            let seg_off = self.abs_offset();
            let op = self.int()?;
            match op {
                PATH_MOVE => {
                    if self.remaining() < 2 * num_bytes {
                        return Err(self.err("truncated path move segment"));
                    }
                    out.push(PathSegment::Move {
                        x: self.number()?,
                        y: self.number()?,
                    });
                }
                PATH_LINE => {
                    if self.remaining() < 2 * num_bytes {
                        return Err(self.err("truncated path line segment"));
                    }
                    out.push(PathSegment::Line {
                        x: self.number()?,
                        y: self.number()?,
                    });
                }
                PATH_CUBIC => {
                    if self.remaining() < 6 * num_bytes {
                        return Err(self.err("truncated path cubic segment"));
                    }
                    out.push(PathSegment::Cubic {
                        x1: self.number()?,
                        y1: self.number()?,
                        x2: self.number()?,
                        y2: self.number()?,
                        x: self.number()?,
                        y: self.number()?,
                    });
                }
                PATH_CLOSE => out.push(PathSegment::Close),
                _ => {
                    return Err(RasterError::invalid_scene(
                        format!("invalid path segment opcode {op}"),
                        self.target,
                        seg_off,
                    ));
                }
            }
        }
        Ok(out)
    }

    fn stops(&mut self) -> Result<Vec<GradientStop>, RasterError> {
        let min_bytes = 4 + 2 * if self.wide { 8 } else { 4 };
        let count = self.count(min_bytes)?;
        let mut out = Vec::with_capacity(count);
        for _ in 0..count {
            out.push(GradientStop {
                position: self.number()?,
                color: self.string()?,
                opacity: self.number()?,
            });
        }
        Ok(out)
    }

    fn shading(&mut self) -> Result<Option<GradientClip>, RasterError> {
        let count = self.int()?;
        if count == -1 {
            return Ok(None);
        }
        if count < 0 {
            return Err(self.err("invalid shading transform count"));
        }
        let mat_bytes = 6 * if self.wide { 8 } else { 4 };
        let n = count as usize;
        if n > self.remaining() / mat_bytes {
            return Err(self.err("shading transform count exceeds remaining bytes"));
        }
        let mut transforms = Vec::with_capacity(n);
        for _ in 0..n {
            transforms.push(self.matrix()?);
        }
        Ok(Some(GradientClip {
            axial: AxialShading {
                transforms,
                start_x: self.number()?,
                end_x: self.number()?,
                y: self.number()?,
                start_bounded: self.bool()?,
                end_bounded: self.bool()?,
            },
        }))
    }

    fn style(&mut self) -> Result<DrawStyle, RasterError> {
        let fill_alpha = self.number()?;
        let stroke_alpha = self.number()?;
        let even_odd = self.bool()?;
        let cap = self.int()?;
        let join = self.int()?;
        let miter = self.number()?;
        let num_bytes = if self.wide { 8 } else { 4 };
        let dash_count = self.count(num_bytes)?;
        let mut dash = Vec::with_capacity(dash_count);
        for _ in 0..dash_count {
            dash.push(self.number()?);
        }
        let dash_offset = self.number()?;
        let blend_off = self.abs_offset();
        let blend_code = self.int()?;
        let blend = BlendMode::from_code(blend_code).ok_or_else(|| {
            RasterError::invalid_scene(
                format!("invalid blend mode {blend_code}"),
                self.target,
                blend_off,
            )
        })?;
        Ok(DrawStyle {
            fill_alpha,
            stroke_alpha,
            even_odd,
            cap,
            join,
            miter,
            dash,
            dash_offset,
            blend,
        })
    }

    fn glyphs(&mut self) -> Result<Vec<GlyphRun>, RasterError> {
        let total = self.int()?;
        if total < 0 {
            return Err(self.err("negative glyph count"));
        }
        let mut remaining = total as usize;
        let mut runs = Vec::new();
        while remaining > 0 {
            let count_i32 = self.int()?;
            if count_i32 < 1 || (count_i32 as usize) > remaining {
                return Err(self.err("invalid scene glyph run count"));
            }
            let count = count_i32 as usize;
            let upem = self.int()?;
            let font_bounds = if self.bool()? {
                Some([self.int()?, self.int()?, self.int()?, self.int()?])
            } else {
                None
            };
            let stroke_width = self.number()?;
            let scale_x = self.number()?;
            let scale_y = self.number()?;
            let item_bytes = 4 + 2 * if self.wide { 8 } else { 4 };
            if count > self.remaining() / item_bytes {
                return Err(self.err("glyph run items exceed remaining bytes"));
            }
            let mut glyphs = Vec::with_capacity(count);
            for _ in 0..count {
                glyphs.push(GlyphItem {
                    outline: self.string()?,
                    x: self.number()?,
                    y: self.number()?,
                });
            }
            runs.push(GlyphRun {
                upem,
                font_bounds,
                stroke_width,
                scale_x,
                scale_y,
                glyphs,
            });
            remaining -= count;
        }
        Ok(runs)
    }

    fn paint_path(&mut self) -> Result<PathPaint, RasterError> {
        Ok(PathPaint {
            path: self.path()?,
            fill: self.string()?,
            stroke: self.string()?,
            line_width: self.number()?,
            stroke_geometry: self.string()?,
            stroke_non_rectangular: self.bool()?,
        })
    }

    fn nested(&mut self, layer_delta: usize, chart_delta: usize) -> Result<Vec<DrawCommand>, RasterError> {
        let next_layer = self.layer_depth.saturating_add(layer_delta);
        let next_chart = self.chart_depth.saturating_add(chart_delta);
        if next_layer > MAX_LAYER_DEPTH {
            return Err(RasterError::LimitExceeded(format!(
                "nested layer depth exceeds {MAX_LAYER_DEPTH}"
            )));
        }
        if next_chart > MAX_CHART_NESTING_DEPTH {
            return Err(RasterError::LimitExceeded(format!(
                "nested chart tile depth exceeds {MAX_CHART_NESTING_DEPTH}"
            )));
        }
        let length_i32 = self.int()?;
        if length_i32 < 4 || (length_i32 as usize) > self.remaining() {
            return Err(self.err("invalid nested scene span"));
        }
        let length = length_i32 as usize;
        let sub_base = self.abs_base + self.offset;
        let sub_data = &self.data[self.offset..self.offset + length];
        self.offset += length;
        let mut sub = SceneCursor {
            data: sub_data,
            offset: 0,
            abs_base: sub_base,
            wide: self.wide,
            strings: self.strings,
            target: self.target,
            layer_depth: next_layer,
            chart_depth: next_chart,
        };
        let cmds = sub.commands()?;
        if sub.offset != sub.data.len() {
            return Err(RasterError::invalid_scene(
                "invalid nested scene command length",
                self.target,
                sub.abs_offset(),
            ));
        }
        Ok(cmds)
    }

    fn read_sampling(&mut self) -> Result<Option<bool>, RasterError> {
        let off = self.abs_offset();
        let mode = self.int()?;
        match mode {
            SAMPLE_AUTO => Ok(None),
            SAMPLE_NEAREST => Ok(Some(false)),
            SAMPLE_LINEAR => Ok(Some(true)),
            _ => Err(RasterError::invalid_scene(
                format!("invalid image sampling mode {mode}"),
                self.target,
                off,
            )),
        }
    }

    /// Decode a single command at the current offset and return how many logical
    /// command slots it consumed (usually 1, or `row_count` for `OP_IMAGE_ROW`).
    pub fn read_command(&mut self, remaining_cmds: usize) -> Result<(DrawCommand, usize), RasterError> {
        let op_offset = self.abs_offset();
        let opcode = self.int()?;
        match opcode {
            OP_FILL_RECT => Ok((
                DrawCommand::FillRect {
                    rect: self.rect()?,
                    color: self.string()?,
                    screen_fractional: self.bool()?,
                },
                1,
            )),
            OP_GRADIENT_RECT => Ok((
                DrawCommand::GradientRect {
                    rect: self.rect()?,
                    stops: self.stops()?,
                },
                1,
            )),
            OP_RADIAL_GRADIENT_RECT => {
                let rect = self.rect()?;
                let stops = self.stops()?;
                let circles = [
                    self.number()?,
                    self.number()?,
                    self.number()?,
                    self.number()?,
                    self.number()?,
                    self.number()?,
                ];
                Ok((
                    DrawCommand::RadialGradientRect {
                        rect,
                        stops,
                        circles,
                    },
                    1,
                ))
            }
            OP_PATTERN_RECT => Ok((
                DrawCommand::PatternRect {
                    rect: self.rect()?,
                    period: self.number()?,
                    mask: self.bytes()?,
                    zero: self.string()?,
                    one: self.string()?,
                    screen_device: self.bool()?,
                },
                1,
            )),
            OP_STROKE_RECT => Ok((
                DrawCommand::StrokeRect {
                    rect: self.rect()?,
                    color: self.string()?,
                    line_width: self.number()?,
                    screen_fractional: self.bool()?,
                },
                1,
            )),
            OP_GLYPHS => Ok((
                DrawCommand::Glyphs {
                    x: self.number()?,
                    y: self.number()?,
                    color: self.string()?,
                    runs: self.glyphs()?,
                },
                1,
            )),
            OP_IMAGE => {
                let rect = self.rect()?;
                let key = self.string()?;
                let interpolate = self.read_sampling()?;
                let preserve_pixels = self.bool()?;
                let crop = if self.bool()? {
                    Some(ImageCrop {
                        clip: self.rect()?,
                        visible: self.rect()?,
                    })
                } else {
                    None
                };
                Ok((
                    DrawCommand::Image {
                        rect,
                        key,
                        interpolate,
                        preserve_pixels,
                        crop,
                    },
                    1,
                ))
            }
            OP_IMAGE_ROW => {
                let row_count_i32 = self.int()?;
                let num_bytes = if self.wide { 8 } else { 4 };
                if row_count_i32 < 2
                    || (row_count_i32 as usize) > remaining_cmds
                    || (row_count_i32 as usize) > self.remaining() / num_bytes
                {
                    return Err(self.err("invalid scene image row"));
                }
                let row_count = row_count_i32 as usize;
                let key = self.string()?;
                let interpolate = self.read_sampling()?;
                let preserve_pixels = self.bool()?;
                let y = self.number()?;
                let width = self.number()?;
                let height = self.number()?;
                let mut x_positions = Vec::with_capacity(row_count);
                for _ in 0..row_count {
                    x_positions.push(self.number()?);
                }
                Ok((
                    DrawCommand::ImageRow {
                        key,
                        interpolate,
                        preserve_pixels,
                        y,
                        width,
                        height,
                        x_positions,
                    },
                    row_count,
                ))
            }
            OP_PATH => Ok((
                DrawCommand::Path {
                    paint: self.paint_path()?,
                },
                1,
            )),
            OP_OUTLINED_PATH => {
                let paint = self.paint_path()?;
                let outline = self.path()?;
                let stroke_bounds = if self.bool()? {
                    Some(self.bounds()?)
                } else {
                    None
                };
                Ok((
                    DrawCommand::OutlinedPath {
                        paint,
                        outline,
                        stroke_bounds,
                    },
                    1,
                ))
            }
            OP_DASHED_PATH => {
                let paint = self.paint_path()?;
                let outer = self.count(4)?;
                let num_bytes = if self.wide { 8 } else { 4 };
                let mut pieces = Vec::with_capacity(outer);
                for _ in 0..outer {
                    let inner = self.count(2 * num_bytes)?;
                    let mut pts = Vec::with_capacity(inner);
                    for _ in 0..inner {
                        pts.push((self.number()?, self.number()?));
                    }
                    pieces.push(pts);
                }
                Ok((DrawCommand::DashedPath { paint, pieces }, 1))
            }
            OP_RECTANGLE_DASHED_PATH => {
                let paint = self.paint_path()?;
                let item_bytes = 8 + 3 * if self.wide { 8 } else { 4 };
                let count = self.count(item_bytes)?;
                let mut spans = Vec::with_capacity(count);
                for _ in 0..count {
                    spans.push(RectangleDashSpan {
                        edge: self.int()?,
                        length: self.number()?,
                        start: self.number()?,
                        end: self.number()?,
                        join: self.bool()?,
                    });
                }
                Ok((DrawCommand::RectangleDashedPath { paint, spans }, 1))
            }
            OP_TEXT_RULE => Ok((
                DrawCommand::TextRule {
                    paint: self.paint_path()?,
                },
                1,
            )),
            OP_TRANSFORM => Ok((
                DrawCommand::Transform {
                    matrix: self.matrix()?,
                },
                1,
            )),
            OP_CLIP_RECT => Ok((
                DrawCommand::ClipRect {
                    rect: self.rect()?,
                    shading: self.shading()?,
                },
                1,
            )),
            OP_IMAGE_FRAME => Ok((
                DrawCommand::ImageFrame {
                    rect: self.rect()?,
                },
                1,
            )),
            OP_BITMAP_GLYPH => {
                let rect = self.rect()?;
                let key = self.string()?;
                let interpolate = self.read_sampling()?;
                let ppem_x = self.int()?;
                let ppem_y = self.int()?;
                let opacity = self.number()?;
                if ppem_x < 0
                    || ppem_y < 0
                    || !opacity.is_finite()
                    || !(0.0..=1.0).contains(&opacity)
                {
                    return Err(self.err("invalid scene bitmap glyph"));
                }
                Ok((
                    DrawCommand::BitmapGlyph {
                        rect,
                        key,
                        interpolate,
                        ppem_x,
                        ppem_y,
                        opacity,
                    },
                    1,
                ))
            }
            OP_STYLE => Ok((
                DrawCommand::Style {
                    style: self.style()?,
                },
                1,
            )),
            OP_PIXEL_CENTERS => Ok((DrawCommand::PixelCenters, 1)),
            OP_INTEGER_SCREEN_GLYPHS => Ok((DrawCommand::IntegerScreenGlyphs, 1)),
            OP_RESTORE => Ok((DrawCommand::Restore, 1)),
            OP_CLIP_PATH => {
                let even_odd = self.bool()?;
                let target = if self.bool()? {
                    ClipTarget::Rect(self.bounds()?)
                } else {
                    ClipTarget::Path(self.path()?)
                };
                let shading = self.shading()?;
                Ok((
                    DrawCommand::ClipPath {
                        even_odd,
                        target,
                        shading,
                    },
                    1,
                ))
            }
            OP_LAYER => Ok((
                DrawCommand::Layer {
                    opacity: self.number()?,
                    commands: self.nested(1, 0)?,
                },
                1,
            )),
            OP_MASK => Ok((
                DrawCommand::Mask {
                    luminosity: self.bool()?,
                    backdrop: self.string()?,
                    transfer: self.string()?,
                    mask: self.nested(2, 0)?,
                    commands: self.nested(1, 0)?,
                },
                1,
            )),
            OP_TILE => Ok((
                DrawCommand::Tile {
                    width: self.number()?,
                    height: self.number()?,
                    columns: self.int()?,
                    rows: self.int()?,
                    matrix: self.matrix()?,
                    resolution_x: self.number()?,
                    resolution_y: self.number()?,
                    replay: self.bool()?,
                    commands: self.nested(1, 0)?,
                },
                1,
            )),
            OP_CHART_TILE => Ok((
                DrawCommand::ChartTile {
                    key: self.string()?,
                    commands: self.nested(0, 1)?,
                },
                1,
            )),
            _ => Err(RasterError::unsupported_opcode(
                self.target,
                opcode,
                op_offset,
            )),
        }
    }

    pub fn commands(&mut self) -> Result<Vec<DrawCommand>, RasterError> {
        let count = self.count(4)?;
        let mut cmds = Vec::new();
        let mut remaining = count;
        while remaining > 0 {
            let (cmd, consumed) = self.read_command(remaining)?;
            cmds.push(cmd);
            remaining -= consumed;
        }
        Ok(cmds)
    }
}

/// Decode a single region's command stream strictly from a pre-parsed index.
pub fn decode_region_commands(
    bytes: &[u8],
    index: &SceneIndex,
    region_index: usize,
    target: &str,
) -> Result<Vec<DrawCommand>, RasterError> {
    let header = index.regions.get(region_index).ok_or_else(|| {
        RasterError::invalid_scene(
            format!("region index {region_index} out of bounds"),
            target,
            -1,
        )
    })?;
    let mut cursor = SceneCursor::new(
        &bytes[header.cmd_start..header.cmd_end],
        header.cmd_start,
        index.wide,
        &index.strings,
        target,
    );
    let cmds = cursor.commands()?;
    if cursor.offset != cursor.data.len() {
        return Err(RasterError::invalid_scene(
            format!(
                "invalid scene command stream length (read {}, total {})",
                cursor.offset,
                cursor.data.len()
            ),
            target,
            cursor.abs_offset(),
        ));
    }
    Ok(cmds)
}

/// Decode a single node's command slice strictly from a pre-parsed index.
pub fn decode_node_commands(
    bytes: &[u8],
    index: &SceneIndex,
    region_header: &SceneRegionHeader,
    node: &SceneNode,
    target: &str,
) -> Result<Vec<DrawCommand>, RasterError> {
    if node.command_count == 0 {
        return Ok(Vec::new());
    }
    let slice = &bytes[region_header.cmd_start + node.byte_offset..region_header.cmd_start + node.byte_end];
    let mut cursor = SceneCursor::new(
        slice,
        region_header.cmd_start + node.byte_offset,
        index.wide,
        &index.strings,
        target,
    );
    let mut cmds = Vec::new();
    let mut remaining = node.command_count;
    while remaining > 0 {
        let (cmd, consumed) = cursor.read_command(remaining)?;
        cmds.push(cmd);
        remaining -= consumed;
    }
    if cursor.offset != cursor.data.len() {
        return Err(RasterError::invalid_scene(
            format!(
                "node \"{}\" command span length mismatch (read {}, total {})",
                node.node_id,
                cursor.offset,
                cursor.data.len()
            ),
            target,
            cursor.abs_offset(),
        ));
    }
    Ok(cmds)
}

/// Decode the entire ODC2 scene buffer into owned typed structs.
pub fn decode_scene(bytes: &[u8], target: &str) -> Result<SceneDocument, RasterError> {
    let index = parse_scene_index(bytes, target)?;
    let mut regions = Vec::with_capacity(index.regions.len());
    for header in &index.regions {
        let region_target = if target.is_empty() {
            format!("region:{}", header.index)
        } else {
            target.to_owned()
        };
        let commands = decode_region_commands(bytes, &index, header.index, &region_target)?;
        regions.push(SceneRegion {
            index: header.index,
            width: header.width,
            height: header.height,
            stroke_raster: header.stroke_raster,
            glyph_raster: header.glyph_raster,
            backing_clip: header.backing_clip,
            nodes: header.nodes.clone(),
            commands,
        });
    }
    Ok(SceneDocument {
        wide: index.wide,
        strings: index.strings,
        regions,
        grid: index.grid,
    })
}
