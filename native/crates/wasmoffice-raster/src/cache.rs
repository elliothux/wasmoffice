//! Retained scene raster cache with exact node-hash reuse and dirty-rect incremental redraw.
//!
//! Never overwrites or pollutes cached entries on any decode, budget, resource, or execution error.

use std::collections::HashMap;
use std::sync::{Arc, Mutex};

use sha2::{Digest, Sha256};
use tiny_skia::Pixmap;

use crate::budget::{RenderOutput, WorkingSetTracker, validate_and_estimate_render};
use crate::chart_cache::ChartTileCache;
use crate::cursor::{
    DrawCommand, RasterMode, SceneMatrix, SceneRect, decode_node_commands, decode_region_commands,
    parse_scene_index,
};
use crate::error::RasterError;
use crate::executor::{
    ExecContext, ExecuteOptions, RegionHints, encode_tracked_output, execute_commands,
    render_commands_to_pixmap_tracked, resolve_dimensions, validate_png_encode_working_set,
};
use crate::surface::{RasterSurface, RenderBackground};

#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub struct CacheKey {
    pub session_id: String,
    pub content_identity: String,
    pub resource_generation: u64,
    pub scale_bits: u64,
    pub width: u32,
    pub height: u32,
    pub background: RenderBackground,
}

impl CacheKey {
    pub fn new(
        session_id: impl Into<String>,
        content_identity: impl Into<String>,
        resource_generation: u64,
        scale: f64,
        width: u32,
        height: u32,
        background: RenderBackground,
    ) -> Self {
        Self {
            session_id: session_id.into(),
            content_identity: content_identity.into(),
            resource_generation,
            scale_bits: (scale + 0.0).to_bits(),
            width,
            height,
            background,
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct CachedNode {
    pub node_id: String,
    pub content_hash: u64,
    pub bounds: SceneRect,
}

#[derive(Clone, Debug)]
pub struct CachedRenderResult {
    pub width: u32,
    pub height: u32,
    pub stride: u32,
    pub output: RenderOutput,
    pub bytes: Vec<u8>,
    pub reused_full: bool,
    pub incremental_dirty_rect: Option<[i32; 4]>,
    pub peak_working_set_bytes: u64,
}

struct CacheEntry {
    key: CacheKey,
    region_width: f64,
    region_height: f64,
    stroke_raster: RasterMode,
    glyph_raster: RasterMode,
    backing_clip: bool,
    preamble_hash: [u8; 32],
    trailer_hash: [u8; 32],
    pixmap: Pixmap,
    nodes: Vec<CachedNode>,
}

fn hash_bytes(bytes: &[u8]) -> [u8; 32] {
    let mut hasher = Sha256::new();
    hasher.update(bytes);
    let out = hasher.finalize();
    let mut arr = [0u8; 32];
    arr.copy_from_slice(&out);
    arr
}

fn union_bounds(a: Option<[f64; 4]>, b: SceneRect) -> Option<[f64; 4]> {
    if !(b.width >= 0.0 && b.height >= 0.0)
        || !b.x.is_finite()
        || !b.y.is_finite()
        || !b.width.is_finite()
        || !b.height.is_finite()
    {
        return None;
    }
    let bl = b.x;
    let bt = b.y;
    let br = b.x + b.width;
    let bb = b.y + b.height;
    match a {
        None => Some([bl, bt, br, bb]),
        Some([al, at, ar, ab]) => Some([al.min(bl), at.min(bt), ar.max(br), ab.max(bb)]),
    }
}

fn rects_intersect(a: [i32; 4], b: [i32; 4]) -> bool {
    a[0] < b[2] && a[2] > b[0] && a[1] < b[3] && a[3] > b[1]
}

fn rect_to_device(r: SceneRect, sx: f64, sy: f64, pad: i32, w: i32, h: i32) -> [i32; 4] {
    let l = ((r.x * sx).floor() as i32 - pad).clamp(0, w);
    let t = ((r.y * sy).floor() as i32 - pad).clamp(0, h);
    let r_x = (((r.x + r.width) * sx).ceil() as i32 + pad).clamp(l, w);
    let b_y = (((r.y + r.height) * sy).ceil() as i32 + pad).clamp(t, h);
    [l, t, r_x, b_y]
}

#[derive(Default)]
pub struct SceneCache {
    entries: HashMap<String, CacheEntry>,
}

impl SceneCache {
    pub fn new() -> Self {
        Self {
            entries: HashMap::new(),
        }
    }

    pub fn invalidate_session(&mut self, session_id: &str) {
        self.entries.remove(session_id);
    }

    pub fn clear(&mut self) {
        self.entries.clear();
    }

    pub fn has_session(&self, session_id: &str) -> bool {
        self.entries.contains_key(session_id)
    }

    /// Render a scene using the retained cache for `key.session_id`.
    ///
    /// - Full cache hit when `CacheKey` and all node hashes match (`reused_full = true`).
    /// - Incremental dirty-rect redraw when session, `resource_generation`, `scale`,
    ///   `width`, `height`, `background`, and region dims match and only a subset of
    ///   nodes changed.
    /// - Guarantees the cache is NEVER overwritten or polluted when any error occurs.
    pub fn render_cached(
        &mut self,
        key: CacheKey,
        scene_bytes: &[u8],
        options: &ExecuteOptions<'_>,
    ) -> Result<CachedRenderResult, RasterError> {
        let default_target = format!("region:{}", options.region_index);
        let target = options.target.unwrap_or(&default_target);
        let index = parse_scene_index(scene_bytes, target)?;
        let header = index.regions.get(options.region_index).ok_or_else(|| {
            RasterError::invalid_scene(
                format!("region index {} out of bounds", options.region_index),
                target,
                -1,
            )
        })?;
        let (width, height, scale_x, scale_y) =
            resolve_dimensions(header.width, header.height, options, target)?;
        let base_estimate = validate_and_estimate_render(
            width,
            height,
            options.output,
            options.limits,
            1,
            scene_bytes.len() as u64,
        )?;
        let base_live = (scene_bytes.len() as u64)
            .checked_add(base_estimate.surface_bytes)
            .ok_or_else(|| RasterError::LimitExceeded("working set overflows".into()))?;
        validate_png_encode_working_set(width, options.output, options.limits, base_live)?;

        let new_nodes: Vec<CachedNode> = header
            .nodes
            .iter()
            .map(|n| CachedNode {
                node_id: n.node_id.clone(),
                content_hash: n.content_hash,
                bounds: n.bounds,
            })
            .collect();

        let preamble_range = match header.nodes.first() {
            Some(first) => header.cmd_start + 4..header.cmd_start + first.byte_offset,
            None => header.cmd_start + 4..header.cmd_end,
        };
        let trailer_range = match header.nodes.last() {
            Some(last) => header.cmd_start + last.byte_end..header.cmd_end,
            None => header.cmd_end..header.cmd_end,
        };
        let preamble_hash = hash_bytes(&scene_bytes[preamble_range.clone()]);
        let trailer_hash = hash_bytes(&scene_bytes[trailer_range.clone()]);

        let hints = RegionHints {
            width: header.width,
            height: header.height,
            stroke_raster: header.stroke_raster,
            glyph_raster: header.glyph_raster,
            backing_clip: header.backing_clip,
        };

        // 1. Check for exact full cache hit.
        if let Some(existing) = self.entries.get(&key.session_id) {
            let can_reuse_base = existing.key.resource_generation == key.resource_generation
                && existing.key.scale_bits == key.scale_bits
                && existing.key.width == width
                && existing.key.height == height
                && existing.key.background == key.background
                && existing.region_width == header.width
                && existing.region_height == header.height
                && existing.stroke_raster == header.stroke_raster
                && existing.glyph_raster == header.glyph_raster
                && existing.backing_clip == header.backing_clip
                && existing.preamble_hash == preamble_hash
                && existing.trailer_hash == trailer_hash;

            if can_reuse_base
                && existing.key.content_identity == key.content_identity
                && existing.nodes == new_nodes
            {
                let (bytes, peak) =
                    encode_cached_pixmap(&existing.pixmap, scene_bytes.len() as u64, options)?;
                return Ok(CachedRenderResult {
                    width,
                    height,
                    stride: width * 4,
                    output: options.output,
                    bytes,
                    reused_full: true,
                    incremental_dirty_rect: None,
                    peak_working_set_bytes: peak,
                });
            }

            // 2. Try dirty-rect incremental redraw if base matches and nodes are well-bounded.
            if can_reuse_base && !header.nodes.is_empty() && preamble_range.is_empty() && trailer_range.is_empty() {
                if let Some(dirty_rect) = compute_dirty_rect(
                    &existing.nodes,
                    &new_nodes,
                    scale_x,
                    scale_y,
                    width as i32,
                    height as i32,
                ) {
                    let _inc_estimate = validate_and_estimate_render(
                        width,
                        height,
                        options.output,
                        options.limits,
                        2,
                        scene_bytes.len() as u64,
                    )?;
                    if let Some((pixmap, render_peak)) = try_incremental_redraw(
                        &existing.pixmap,
                        dirty_rect,
                        scene_bytes,
                        &index,
                        header,
                        scale_x,
                        scale_y,
                        options,
                        target,
                        hints,
                    )? {
                        let (bytes, encode_peak) =
                            encode_cached_pixmap(&pixmap, scene_bytes.len() as u64, options)?;
                        let peak = render_peak.max(encode_peak);
                        // Commit only after everything succeeded without error.
                        let mut stored_key = key.clone();
                        stored_key.width = width;
                        stored_key.height = height;
                        self.entries.insert(
                            key.session_id.clone(),
                            CacheEntry {
                                key: stored_key,
                                region_width: header.width,
                                region_height: header.height,
                                stroke_raster: header.stroke_raster,
                                glyph_raster: header.glyph_raster,
                                backing_clip: header.backing_clip,
                                preamble_hash,
                                trailer_hash,
                                pixmap,
                                nodes: new_nodes,
                            },
                        );
                        return Ok(CachedRenderResult {
                            width,
                            height,
                            stride: width * 4,
                            output: options.output,
                            bytes,
                            reused_full: false,
                            incremental_dirty_rect: Some(dirty_rect),
                            peak_working_set_bytes: peak,
                        });
                    }
                }
            }
        }

        // 3. Full render fallback. Validate and decode everything before mutating cache.
        let commands = decode_region_commands(scene_bytes, &index, options.region_index, target)?;
        let mut chart_cache = ChartTileCache::new();
        let (pixmap, tracker) = render_commands_to_pixmap_tracked(
            &commands,
            width,
            height,
            scale_x,
            scale_y,
            options,
            target,
            scene_bytes.len() as u64,
            hints,
            &mut chart_cache,
        )?;
        let (bytes, peak) =
            encode_tracked_output(&pixmap, options.output, options.limits, &tracker)?;

        // Commit only on full success.
        let mut stored_key = key.clone();
        stored_key.width = width;
        stored_key.height = height;
        self.entries.insert(
            key.session_id.clone(),
            CacheEntry {
                key: stored_key,
                region_width: header.width,
                region_height: header.height,
                stroke_raster: header.stroke_raster,
                glyph_raster: header.glyph_raster,
                backing_clip: header.backing_clip,
                preamble_hash,
                trailer_hash,
                pixmap,
                nodes: new_nodes,
            },
        );
        Ok(CachedRenderResult {
            width,
            height,
            stride: width * 4,
            output: options.output,
            bytes,
            reused_full: false,
            incremental_dirty_rect: None,
            peak_working_set_bytes: peak,
        })
    }
}

fn encode_cached_pixmap(
    pixmap: &Pixmap,
    scene_bytes_len: u64,
    options: &ExecuteOptions<'_>,
) -> Result<(Vec<u8>, u64), RasterError> {
    let full_surface_bytes = u64::from(pixmap.width())
        .checked_mul(u64::from(pixmap.height()))
        .and_then(|p| p.checked_mul(4))
        .ok_or_else(|| RasterError::LimitExceeded("surface bytes overflows".into()))?;
    let tracker = Arc::new(Mutex::new(WorkingSetTracker::new(
        options.limits.max_working_set_bytes,
    )?));
    {
        let mut guard = tracker
            .lock()
            .map_err(|_| RasterError::InvalidOperation("tracker lock poisoned".into()))?;
        guard.reserve(scene_bytes_len, "scene")?;
        guard.reserve(full_surface_bytes, "full-pixmap")?;
    }
    encode_tracked_output(pixmap, options.output, options.limits, &tracker)
}

fn compute_dirty_rect(
    old_nodes: &[CachedNode],
    new_nodes: &[CachedNode],
    scale_x: f64,
    scale_y: f64,
    width: i32,
    height: i32,
) -> Option<[i32; 4]> {
    let mut old_by_id: HashMap<&str, &CachedNode> = HashMap::with_capacity(old_nodes.len());
    for n in old_nodes {
        old_by_id.insert(&n.node_id, n);
    }
    let mut new_by_id: HashMap<&str, &CachedNode> = HashMap::with_capacity(new_nodes.len());
    for n in new_nodes {
        new_by_id.insert(&n.node_id, n);
    }
    if old_by_id.len() != old_nodes.len() || new_by_id.len() != new_nodes.len() {
        return None;
    }

    // Fall back to full redraw whenever relative draw order (z-order) of common nodes changes.
    let common_old_order: Vec<&str> = old_nodes
        .iter()
        .map(|n| n.node_id.as_str())
        .filter(|id| new_by_id.contains_key(id))
        .collect();
    let common_new_order: Vec<&str> = new_nodes
        .iter()
        .map(|n| n.node_id.as_str())
        .filter(|id| old_by_id.contains_key(id))
        .collect();
    if common_old_order != common_new_order {
        return None;
    }

    let mut dirty: Option<[f64; 4]> = None;
    for n in new_nodes {
        match old_by_id.get(n.node_id.as_str()) {
            Some(old) if old.content_hash == n.content_hash && old.bounds == n.bounds => {}
            Some(old) => {
                dirty = union_bounds(dirty, old.bounds);
                dirty = union_bounds(dirty, n.bounds);
            }
            None => {
                dirty = union_bounds(dirty, n.bounds);
            }
        }
    }
    for old in old_nodes {
        if !new_by_id.contains_key(old.node_id.as_str()) {
            dirty = union_bounds(dirty, old.bounds);
        }
    }

    let [dl, dt, dr, db] = dirty?;
    if dr <= dl || db <= dt {
        return None;
    }
    // Pad by 2px on each side to cover AA and stroke fringe.
    let pad = 2;
    let l = ((dl * scale_x).floor() as i32 - pad).clamp(0, width);
    let t = ((dt * scale_y).floor() as i32 - pad).clamp(0, height);
    let r = ((dr * scale_x).ceil() as i32 + pad).clamp(l, width);
    let b = ((db * scale_y).ceil() as i32 + pad).clamp(t, height);
    if r <= l || b <= t {
        return None;
    }
    // If dirty rect covers the entire canvas, let full redraw handle it.
    if l == 0 && t == 0 && r == width && b == height {
        return None;
    }
    Some([l, t, r, b])
}

#[allow(clippy::too_many_arguments)]
fn try_incremental_redraw(
    base_pixmap: &Pixmap,
    dirty_rect: [i32; 4],
    scene_bytes: &[u8],
    index: &crate::cursor::SceneIndex,
    header: &crate::cursor::SceneRegionHeader,
    scale_x: f64,
    scale_y: f64,
    options: &ExecuteOptions<'_>,
    target: &str,
    hints: RegionHints,
) -> Result<Option<(Pixmap, u64)>, RasterError> {
    let w = base_pixmap.width() as i32;
    let h = base_pixmap.height() as i32;
    let pad = 2;
    let mut node_commands: Vec<Vec<DrawCommand>> = Vec::new();
    for node in &header.nodes {
        let nb = rect_to_device(node.bounds, scale_x, scale_y, pad, w, h);
        if !rects_intersect(nb, dirty_rect) {
            continue;
        }
        if node.bounds.width <= 0.0 || node.bounds.height <= 0.0 {
            return Ok(None);
        }
        let cmds = decode_node_commands(scene_bytes, index, header, node, target)?;
        node_commands.push(cmds);
    }

    let base_bytes = u64::from(base_pixmap.width())
        .checked_mul(u64::from(base_pixmap.height()))
        .and_then(|p| p.checked_mul(4))
        .ok_or_else(|| RasterError::LimitExceeded("surface bytes overflows".into()))?;
    let tracker = Arc::new(Mutex::new(WorkingSetTracker::new(
        options.limits.max_working_set_bytes,
    )?));
    {
        let mut guard = tracker
            .lock()
            .map_err(|_| RasterError::InvalidOperation("tracker lock poisoned".into()))?;
        guard.reserve(scene_bytes.len() as u64, "scene")?;
        guard.reserve(base_bytes, "base-pixmap")?;
    }
    let mut surface = RasterSurface::from_pixmap(base_pixmap.clone(), Some(tracker.clone()))?;
    surface.clear_rect(dirty_rect, options.background);
    surface.clip_rect = dirty_rect;
    surface.transform = SceneMatrix {
        a: scale_x,
        b: 0.0,
        c: 0.0,
        d: scale_y,
        e: 0.0,
        f: 0.0,
    };
    let mut chart_cache = ChartTileCache::new();
    let mut ctx = ExecContext::new(
        target,
        options.outlines,
        options.images,
        options.limits,
        options.cancel,
        hints,
        None,
        &mut chart_cache,
    );
    for cmds in &node_commands {
        let depth_before = surface.stack_depth();
        execute_commands(&mut surface, &mut ctx, cmds)?;
        if surface.stack_depth() != depth_before {
            return Ok(None);
        }
    }
    let peak = tracker
        .lock()
        .map_err(|_| RasterError::InvalidOperation("tracker lock poisoned".into()))?
        .peak_bytes();
    Ok(Some((surface.pixmap.clone(), peak)))
}
