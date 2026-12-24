//! ODC2 binary header, string table, grid geometry, and node directory parser.

use crate::cursor_types::{
    RasterMode, SceneGrid, SceneIndex, SceneNode, SceneRect, SceneRegionHeader,
};
use crate::error::RasterError;
use crate::opcodes::{HEADER_BYTES, NODE_ENTRY_BYTES, ODC2_MAGIC, REGION_HEADER_BYTES};

pub(crate) fn read_i32(bytes: &[u8], offset: usize, target: &str) -> Result<i32, RasterError> {
    let end = offset
        .checked_add(4)
        .ok_or_else(|| RasterError::invalid_scene("offset overflow", target, offset as isize))?;
    let slice = bytes
        .get(offset..end)
        .ok_or_else(|| RasterError::invalid_scene("unexpected EOF reading i32", target, offset as isize))?;
    Ok(i32::from_le_bytes([slice[0], slice[1], slice[2], slice[3]]))
}

pub(crate) fn read_u64(bytes: &[u8], offset: usize, target: &str) -> Result<u64, RasterError> {
    let end = offset
        .checked_add(8)
        .ok_or_else(|| RasterError::invalid_scene("offset overflow", target, offset as isize))?;
    let slice = bytes
        .get(offset..end)
        .ok_or_else(|| RasterError::invalid_scene("unexpected EOF reading u64", target, offset as isize))?;
    Ok(u64::from_le_bytes([
        slice[0], slice[1], slice[2], slice[3], slice[4], slice[5], slice[6], slice[7],
    ]))
}

fn read_f64_finite(bytes: &[u8], offset: usize, target: &str) -> Result<f64, RasterError> {
    let bits = read_u64(bytes, offset, target)?;
    let value = f64::from_bits(bits);
    if !value.is_finite() {
        return Err(RasterError::invalid_scene(
            "non-finite f64 value in scene",
            target,
            offset as isize,
        ));
    }
    // Canonicalize -0.0 to +0.0.
    Ok(value + 0.0)
}

fn decode_string_table(
    bytes: &[u8],
    pool_offset: usize,
    count: usize,
    target: &str,
) -> Result<Vec<String>, RasterError> {
    if count > (bytes.len().saturating_sub(pool_offset)) / 4 {
        return Err(RasterError::invalid_scene(
            "invalid scene string count",
            target,
            pool_offset as isize,
        ));
    }
    let mut strings = Vec::with_capacity(count);
    let mut offset = pool_offset;
    for _ in 0..count {
        let len_i32 = read_i32(bytes, offset, target)?;
        offset += 4;
        if len_i32 < 0 {
            return Err(RasterError::invalid_scene(
                "retained scene string references are not supported without retained pool",
                target,
                (offset - 4) as isize,
            ));
        }
        let len = len_i32 as usize;
        let end = offset.checked_add(len).ok_or_else(|| {
            RasterError::invalid_scene("scene string length overflow", target, (offset - 4) as isize)
        })?;
        let raw = bytes.get(offset..end).ok_or_else(|| {
            RasterError::invalid_scene("scene string exceeds buffer", target, offset as isize)
        })?;
        let value = std::str::from_utf8(raw).map_err(|_| {
            RasterError::invalid_scene("invalid UTF-8 in scene string table", target, offset as isize)
        })?;
        strings.push(value.to_owned());
        offset = end;
    }
    if offset != bytes.len() {
        return Err(RasterError::invalid_scene(
            format!(
                "scene string table ended at {offset}, expected {}",
                bytes.len()
            ),
            target,
            offset as isize,
        ));
    }
    Ok(strings)
}

fn decode_grid(
    bytes: &[u8],
    geometry: usize,
    pool: usize,
    target: &str,
) -> Result<Option<SceneGrid>, RasterError> {
    if geometry == pool {
        return Ok(None);
    }
    if pool.saturating_sub(geometry) < 8 {
        return Err(RasterError::invalid_scene(
            "invalid scene grid geometry span",
            target,
            geometry as isize,
        ));
    }
    let mut offset = geometry;
    let rect_count_i32 = read_i32(bytes, offset, target)?;
    offset += 4;
    if rect_count_i32 < 0 {
        return Err(RasterError::invalid_scene(
            "negative scene grid rect count",
            target,
            (offset - 4) as isize,
        ));
    }
    let rect_count = rect_count_i32 as usize;
    let rect_bytes = rect_count.checked_mul(32).ok_or_else(|| {
        RasterError::invalid_scene("grid rect byte count overflow", target, offset as isize)
    })?;
    let clip_header = offset.checked_add(rect_bytes).ok_or_else(|| {
        RasterError::invalid_scene("grid rect offset overflow", target, offset as isize)
    })?;
    if clip_header.checked_add(4).map_or(true, |end| end > pool) {
        return Err(RasterError::invalid_scene(
            "scene grid rects exceed geometry span",
            target,
            offset as isize,
        ));
    }
    let mut rects = Vec::with_capacity(rect_count);
    for _ in 0..rect_count {
        let x = read_f64_finite(bytes, offset, target)?;
        let y = read_f64_finite(bytes, offset + 8, target)?;
        let width = read_f64_finite(bytes, offset + 16, target)?;
        let height = read_f64_finite(bytes, offset + 24, target)?;
        rects.push(SceneRect {
            x,
            y,
            width,
            height,
        });
        offset += 32;
    }

    let clip_count_i32 = read_i32(bytes, offset, target)?;
    offset += 4;
    if clip_count_i32 < 0 {
        return Err(RasterError::invalid_scene(
            "negative scene grid clip count",
            target,
            (offset - 4) as isize,
        ));
    }
    let clip_count = clip_count_i32 as usize;
    let clip_bytes = clip_count.checked_mul(32).ok_or_else(|| {
        RasterError::invalid_scene("grid clip byte count overflow", target, offset as isize)
    })?;
    let end = offset.checked_add(clip_bytes).ok_or_else(|| {
        RasterError::invalid_scene("grid clip offset overflow", target, offset as isize)
    })?;
    if end != pool {
        return Err(RasterError::invalid_scene(
            "scene grid clips do not match pool boundary",
            target,
            offset as isize,
        ));
    }
    let mut clips = Vec::with_capacity(clip_count);
    for _ in 0..clip_count {
        let x = read_f64_finite(bytes, offset, target)?;
        let y = read_f64_finite(bytes, offset + 8, target)?;
        let width = read_f64_finite(bytes, offset + 16, target)?;
        let height = read_f64_finite(bytes, offset + 24, target)?;
        clips.push(SceneRect {
            x,
            y,
            width,
            height,
        });
        offset += 32;
    }
    Ok(Some(SceneGrid { rects, clips }))
}

/// Validate ODC2 header, region directory, node spans, grid, and string table.
pub fn parse_scene_index(bytes: &[u8], target: &str) -> Result<SceneIndex, RasterError> {
    if bytes.len() < HEADER_BYTES {
        return Err(RasterError::invalid_scene(
            "FlatSceneBuffer is shorter than 28-byte header",
            target,
            0,
        ));
    }
    let magic = read_i32(bytes, 0, target)?;
    if magic != ODC2_MAGIC {
        return Err(RasterError::invalid_scene(
            "invalid FlatSceneBuffer ODC2 magic header",
            target,
            0,
        ));
    }
    let count_i32 = read_i32(bytes, 4, target)?;
    let pool_i32 = read_i32(bytes, 8, target)?;
    let string_count_i32 = read_i32(bytes, 12, target)?;
    let wide_flag = read_i32(bytes, 16, target)?;
    let geometry_i32 = read_i32(bytes, 20, target)?;
    let directory_i32 = read_i32(bytes, 24, target)?;

    if wide_flag != 0 && wide_flag != 1 {
        return Err(RasterError::invalid_scene(
            format!("invalid wide flag {wide_flag}"),
            target,
            16,
        ));
    }
    if count_i32 < 0 || pool_i32 < 0 || string_count_i32 < 0 || geometry_i32 < 0 || directory_i32 < 0
    {
        return Err(RasterError::invalid_scene(
            "negative header table offset or count",
            target,
            4,
        ));
    }
    let count = count_i32 as usize;
    let pool = pool_i32 as usize;
    let string_count = string_count_i32 as usize;
    let geometry = geometry_i32 as usize;
    let directory = directory_i32 as usize;

    let header_end = count
        .checked_mul(4)
        .and_then(|n| HEADER_BYTES.checked_add(n))
        .ok_or_else(|| RasterError::invalid_scene("header size overflow", target, 4))?;
    if header_end > directory || directory > geometry || geometry > pool || pool > bytes.len() {
        return Err(RasterError::invalid_scene(
            "invalid scene table boundaries",
            target,
            8,
        ));
    }
    if string_count
        .checked_mul(4)
        .and_then(|n| pool.checked_add(n))
        .map_or(true, |end| end > bytes.len())
    {
        return Err(RasterError::invalid_scene(
            "invalid scene string table header",
            target,
            12,
        ));
    }

    let strings = decode_string_table(bytes, pool, string_count, target)?;
    let grid = decode_grid(bytes, geometry, pool, target)?;

    let mut offsets = Vec::with_capacity(count);
    for i in 0..count {
        let off = read_i32(bytes, HEADER_BYTES + i * 4, target)?;
        if off < 0 {
            return Err(RasterError::invalid_scene(
                "negative region offset",
                target,
                (HEADER_BYTES + i * 4) as isize,
            ));
        }
        offsets.push(off as usize);
    }

    let mut node_offset = directory;
    let mut regions = Vec::with_capacity(count);
    for i in 0..count {
        let offset = offsets[i];
        let end = if i + 1 == count {
            directory
        } else {
            offsets[i + 1]
        };
        if offset < header_end
            || offset.checked_add(32).map_or(true, |m| m > end)
            || end > directory
        {
            return Err(RasterError::invalid_scene(
                "invalid scene region offset or span",
                target,
                (HEADER_BYTES + i * 4) as isize,
            ));
        }
        let width = read_f64_finite(bytes, offset, target)?;
        let height = read_f64_finite(bytes, offset + 8, target)?;
        let stroke_code = read_i32(bytes, offset + 16, target)?;
        let glyph_code = read_i32(bytes, offset + 20, target)?;
        let backing_clip = read_i32(bytes, offset + 24, target)? != 0;
        let stroke_raster = RasterMode::from_code(stroke_code).ok_or_else(|| {
            RasterError::invalid_scene(
                format!("invalid stroke raster mode {stroke_code}"),
                target,
                (offset + 16) as isize,
            )
        })?;
        let glyph_raster = RasterMode::from_code(glyph_code).ok_or_else(|| {
            RasterError::invalid_scene(
                format!("invalid glyph raster mode {glyph_code}"),
                target,
                (offset + 20) as isize,
            )
        })?;

        if node_offset.checked_add(4).map_or(true, |m| m > geometry) {
            return Err(RasterError::invalid_scene(
                "missing scene node count",
                target,
                node_offset as isize,
            ));
        }
        let node_count_i32 = read_i32(bytes, node_offset, target)?;
        node_offset += 4;
        if node_count_i32 < 0 {
            return Err(RasterError::invalid_scene(
                "negative scene node count",
                target,
                (node_offset - 4) as isize,
            ));
        }
        let node_count = node_count_i32 as usize;
        if node_count > (geometry.saturating_sub(node_offset)) / NODE_ENTRY_BYTES {
            return Err(RasterError::invalid_scene(
                "invalid scene node count",
                target,
                (node_offset - 4) as isize,
            ));
        }

        let cmd_start = offset + REGION_HEADER_BYTES;
        let cmd_len = end - cmd_start;
        let mut last_end = 4usize;
        let mut nodes = Vec::with_capacity(node_count);
        for _ in 0..node_count {
            let entry = node_offset;
            node_offset += NODE_ENTRY_BYTES;
            let id_idx = read_i32(bytes, entry, target)?;
            let node_id = strings
                .get(id_idx as usize)
                .filter(|_| id_idx >= 0)
                .ok_or_else(|| {
                    RasterError::invalid_scene(
                        "invalid scene node id string index",
                        target,
                        entry as isize,
                    )
                })?
                .clone();
            let start_i32 = read_i32(bytes, entry + 4, target)?;
            let end_i32 = read_i32(bytes, entry + 8, target)?;
            let cmd_count_i32 = read_i32(bytes, entry + 12, target)?;
            if start_i32 < 0 || end_i32 < 0 || cmd_count_i32 < 0 {
                return Err(RasterError::invalid_scene(
                    "negative scene node span",
                    target,
                    (entry + 4) as isize,
                ));
            }
            let start = start_i32 as usize;
            let end_at = end_i32 as usize;
            let command_count = cmd_count_i32 as usize;
            if start < last_end
                || end_at < start
                || end_at > cmd_len
                || (end_at == start) != (command_count == 0)
            {
                return Err(RasterError::invalid_scene(
                    "invalid scene node span",
                    target,
                    (entry + 4) as isize,
                ));
            }
            last_end = end_at;
            let content_hash = read_u64(bytes, entry + 16, target)?;
            let bx = read_f64_finite(bytes, entry + 24, target)?;
            let by = read_f64_finite(bytes, entry + 32, target)?;
            let bw = read_f64_finite(bytes, entry + 40, target)?;
            let bh = read_f64_finite(bytes, entry + 48, target)?;
            nodes.push(SceneNode {
                node_id,
                byte_offset: start,
                byte_end: end_at,
                command_count,
                content_hash,
                bounds: SceneRect {
                    x: bx,
                    y: by,
                    width: bw,
                    height: bh,
                },
            });
        }

        regions.push(SceneRegionHeader {
            index: i,
            width,
            height,
            stroke_raster,
            glyph_raster,
            backing_clip,
            cmd_start,
            cmd_end: end,
            nodes,
        });
    }

    if node_offset != geometry {
        return Err(RasterError::invalid_scene(
            "scene node directory does not match geometry offset",
            target,
            node_offset as isize,
        ));
    }

    Ok(SceneIndex {
        wide: wide_flag == 1,
        strings,
        regions,
        grid,
    })
}

