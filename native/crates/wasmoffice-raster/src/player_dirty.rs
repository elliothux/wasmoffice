//! Effective transform stack, tight dirty-rect bounds, dirty-rect overlay patching,
//! and outcome/stats types for `WindowedPlayer`.

use std::collections::{BTreeMap, BTreeSet};

use serde::{Deserialize, Serialize};

use crate::asset_store::{AssetStats, RenderMetrics};
use crate::cpu_ops::{clamp_pixel_bbox, transform_rect_bbox};
use crate::glyph_cache::GlyphCacheStats;
use crate::wosc::*;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum FaultHook {
    #[default]
    None,
    FailOnRegionDraw(u64),
    FailOnAlloc,
    FailOnCommit,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub enum ApplyOutcome {
    Applied {
        generation: u64,
        doc_version: u64,
        resident_nodes: usize,
        dirty_tiles: u32,
        total_tiles: u32,
        redrawn_pixels: u64,
        gpu_redrawn_pixels: u64,
        copied_bytes: u64,
        visited_nodes: u32,
        sorted_nodes: u32,
        prepare_visited_nodes: u32,
        dirty_sorted_nodes: u32,
        raster_visited_nodes: u32,
        overlay_only: bool,
        peak_mask_bytes: u64,
        peak_staging_bytes: u64,
        peak_alloc_bytes: u64,
    },
    NeedResync {
        expected_base: u64,
        got_base: u64,
    },
    WaitingForResource {
        missing: Vec<ResourceRef>,
    },
    Rejected {
        reason: String,
    },
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub enum StageRenderOutcome {
    Ready {
        generation: u64,
        doc_version: u64,
        resident_nodes: usize,
        dirty_tiles: u32,
        total_tiles: u32,
        redrawn_pixels: u64,
        gpu_redrawn_pixels: u64,
        copied_bytes: u64,
        visited_nodes: u32,
        sorted_nodes: u32,
        prepare_visited_nodes: u32,
        dirty_sorted_nodes: u32,
        raster_visited_nodes: u32,
        overlay_only: bool,
        peak_mask_bytes: u64,
        peak_staging_bytes: u64,
        peak_alloc_bytes: u64,
    },
    NeedResync {
        expected_base: u64,
        got_base: u64,
    },
    WaitingForResource {
        missing: Vec<ResourceRef>,
    },
    Rejected {
        reason: String,
    },
}

impl StageRenderOutcome {
    pub(crate) fn into_apply_outcome(self) -> ApplyOutcome {
        match self {
            Self::Ready {
                generation,
                doc_version,
                resident_nodes,
                dirty_tiles,
                total_tiles,
                redrawn_pixels,
                gpu_redrawn_pixels,
                copied_bytes,
                visited_nodes,
                sorted_nodes,
                prepare_visited_nodes,
                dirty_sorted_nodes,
                raster_visited_nodes,
                overlay_only,
                peak_mask_bytes,
                peak_staging_bytes,
                peak_alloc_bytes,
            } => ApplyOutcome::Applied {
                generation,
                doc_version,
                resident_nodes,
                dirty_tiles,
                total_tiles,
                redrawn_pixels,
                gpu_redrawn_pixels,
                copied_bytes,
                visited_nodes,
                sorted_nodes,
                prepare_visited_nodes,
                dirty_sorted_nodes,
                raster_visited_nodes,
                overlay_only,
                peak_mask_bytes,
                peak_staging_bytes,
                peak_alloc_bytes,
            },
            Self::NeedResync {
                expected_base,
                got_base,
            } => ApplyOutcome::NeedResync {
                expected_base,
                got_base,
            },
            Self::WaitingForResource { missing } => ApplyOutcome::WaitingForResource { missing },
            Self::Rejected { reason } => ApplyOutcome::Rejected { reason },
        }
    }
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct PlayerStats {
    pub peak_mask_bytes: u64,
    pub peak_staging_bytes: u64,
    pub peak_alloc_bytes: u64,
    pub last_redrawn_pixels: u64,
    pub last_gpu_redrawn_pixels: u64,
    pub last_copied_bytes: u64,
    pub last_visited_nodes: u32,
    pub last_sorted_nodes: u32,
    pub last_prepare_visited_nodes: u32,
    pub last_dirty_sorted_nodes: u32,
    pub last_raster_visited_nodes: u32,
    pub last_dirty_tiles: u32,
    pub last_total_tiles: u32,
    pub last_overlay_only: bool,
    pub glyph_cache: GlyphCacheStats,
    pub assets: AssetStats,
}

/// Metrics persisted on atomic frame commit.
pub(crate) struct CommitStats {
    pub(crate) redrawn_pixels: u64,
    pub(crate) gpu_redrawn_pixels: u64,
    pub(crate) copied_bytes: u64,
    pub(crate) visited_nodes: u32,
    pub(crate) sorted_nodes: u32,
    pub(crate) prepare_visited_nodes: u32,
    pub(crate) dirty_sorted_nodes: u32,
    pub(crate) raster_visited_nodes: u32,
    pub(crate) dirty_tiles: u32,
    pub(crate) overlay_only: bool,
    pub(crate) peak_mask_bytes: u64,
    pub(crate) peak_staging_bytes: u64,
    pub(crate) peak_alloc_bytes: u64,
}

/// Staged content scene tables boxed so `OverlayOnly` stays tiny on the stack.
pub(crate) struct StagedContent {
    pub(crate) viewport: Option<ViewportSpec>,
    pub(crate) spatials: BTreeMap<u32, Mat2D>,
    pub(crate) clips: BTreeMap<u32, ClipSpec>,
    pub(crate) styles: BTreeMap<u32, StyleSpec>,
    pub(crate) nodes: BTreeMap<u64, DrawNode>,
    pub(crate) overlays: Vec<OverlayItem>,
    pub(crate) new_sorted_ids: Vec<u64>,
    pub(crate) active_refs: BTreeSet<ResourceRef>,
    pub(crate) active_glyphs: BTreeSet<(u64, u64, u32)>,
}

/// Staged scene tables; overlay-only deltas skip cloning all retained content maps.
pub(crate) enum StagedTables {
    OverlayOnly(Vec<OverlayItem>),
    Content(Box<StagedContent>),
}

/// Staged validated scene delta shared across CPU and GPU backends.
pub(crate) struct StagedFrame {
    pub(crate) target_gen: u64,
    pub(crate) doc_ver: u64,
    pub(crate) tables: StagedTables,
    pub(crate) dirty_tiles: BTreeSet<(u32, u32)>,
    pub(crate) total_tiles: u32,
    pub(crate) full_dirty: bool,
    pub(crate) prepare_visited_nodes: u32,
    pub(crate) dirty_sorted_nodes: u32,
}

#[cfg(all(feature = "gpu", target_arch = "wasm32"))]
impl StagedFrame {
    pub(crate) fn resident_nodes(&self, current_len: usize) -> usize {
        match &self.tables {
            StagedTables::OverlayOnly(_) => current_len,
            StagedTables::Content(content) => content.nodes.len(),
        }
    }
}

pub(crate) fn validate_overlay_items(items: &[OverlayItem]) -> Result<(), ApplyOutcome> {
    for item in items {
        if !item.rect.is_finite() {
            return Err(ApplyOutcome::Rejected {
                reason: "invalid_overlay_rect".into(),
            });
        }
    }
    Ok(())
}

/// Shadow scene tables mutated while validating a single `SceneFrame`.
pub(crate) struct ShadowScene {
    pub(crate) viewport: Option<ViewportSpec>,
    pub(crate) spatials: BTreeMap<u32, Mat2D>,
    pub(crate) clips: BTreeMap<u32, ClipSpec>,
    pub(crate) styles: BTreeMap<u32, StyleSpec>,
    pub(crate) nodes: BTreeMap<u64, DrawNode>,
    pub(crate) overlays: Vec<OverlayItem>,
}

pub(crate) struct DeltaFlags {
    pub(crate) changed_ids: BTreeSet<u64>,
    pub(crate) z_order_changed: bool,
    pub(crate) full_dirty: bool,
    pub(crate) content_touched: bool,
}

/// Apply all `SceneDeltaOp` items onto a shadow scene without mutating live player state.
pub(crate) fn apply_scene_delta_ops(
    shadow: &mut ShadowScene,
    ops: &[SceneDeltaOp],
    is_reset: bool,
    has_required_resources: bool,
) -> Result<DeltaFlags, ApplyOutcome> {
    let mut flags = DeltaFlags {
        changed_ids: BTreeSet::new(),
        z_order_changed: false,
        full_dirty: is_reset,
        content_touched: is_reset || has_required_resources,
    };

    for op in ops {
        match op {
            SceneDeltaOp::SetViewport(vp) => {
                if !vp.is_valid() {
                    return Err(ApplyOutcome::Rejected {
                        reason: "invalid_viewport".into(),
                    });
                }
                shadow.viewport = Some(*vp);
                flags.content_touched = true;
                flags.full_dirty = true;
            }
            SceneDeltaOp::UpsertSpatial { spatial_id, matrix } => {
                shadow.spatials.insert(*spatial_id, *matrix);
                flags.content_touched = true;
                flags.full_dirty = true;
            }
            SceneDeltaOp::RemoveSpatial(id) => {
                if shadow.spatials.remove(id).is_none() {
                    return Err(ApplyOutcome::Rejected {
                        reason: format!("RemoveSpatial missing id={id}"),
                    });
                }
                flags.content_touched = true;
                flags.full_dirty = true;
            }
            SceneDeltaOp::UpsertClip { clip_id, clip } => {
                shadow.clips.insert(*clip_id, clip.clone());
                flags.content_touched = true;
                flags.full_dirty = true;
            }
            SceneDeltaOp::RemoveClip(id) => {
                if shadow.clips.remove(id).is_none() {
                    return Err(ApplyOutcome::Rejected {
                        reason: format!("RemoveClip missing id={id}"),
                    });
                }
                flags.content_touched = true;
                flags.full_dirty = true;
            }
            SceneDeltaOp::UpsertStyle { style_id, style } => {
                shadow.styles.insert(*style_id, *style);
                flags.content_touched = true;
                flags.full_dirty = true;
            }
            SceneDeltaOp::RemoveStyle(id) => {
                if shadow.styles.remove(id).is_none() {
                    return Err(ApplyOutcome::Rejected {
                        reason: format!("RemoveStyle missing id={id}"),
                    });
                }
                flags.content_touched = true;
                flags.full_dirty = true;
            }
            SceneDeltaOp::InsertNode(node) => {
                if shadow.nodes.contains_key(&node.id) {
                    return Err(ApplyOutcome::Rejected {
                        reason: format!("duplicate InsertNode id={}", node.id),
                    });
                }
                if node.op.is_state_op() {
                    flags.full_dirty = true;
                }
                flags.changed_ids.insert(node.id);
                shadow.nodes.insert(node.id, node.clone());
                flags.content_touched = true;
            }
            SceneDeltaOp::UpdateNode(node) => {
                let Some(old) = shadow.nodes.get(&node.id).cloned() else {
                    return Err(ApplyOutcome::Rejected {
                        reason: format!("UpdateNode missing id={}", node.id),
                    });
                };
                if old.op.is_state_op() || node.op.is_state_op() {
                    flags.full_dirty = true;
                }
                if old.z_order != node.z_order {
                    flags.z_order_changed = true;
                }
                flags.changed_ids.insert(node.id);
                shadow.nodes.insert(node.id, node.clone());
                flags.content_touched = true;
            }
            SceneDeltaOp::RemoveNode(id) => {
                let Some(old) = shadow.nodes.remove(id) else {
                    return Err(ApplyOutcome::Rejected {
                        reason: format!("RemoveNode missing id={id}"),
                    });
                };
                if old.op.is_state_op() {
                    flags.full_dirty = true;
                }
                flags.changed_ids.insert(*id);
                flags.content_touched = true;
            }
            SceneDeltaOp::EvictRegion(region_id) => {
                let mut evicted = Vec::new();
                shadow.nodes.retain(|_, n| {
                    if n.region_id == *region_id {
                        evicted.push(n.clone());
                        false
                    } else {
                        true
                    }
                });
                for old in &evicted {
                    if old.op.is_state_op() {
                        flags.full_dirty = true;
                    }
                    flags.changed_ids.insert(old.id);
                }
                if !evicted.is_empty() {
                    flags.content_touched = true;
                }
            }
            SceneDeltaOp::UpdateOverlay(items) => {
                validate_overlay_items(items)?;
                shadow.overlays = items.clone();
            }
        }
    }
    Ok(flags)
}

/// Staged straight-RGBA8 patch `(x, y, w, h, rgba_bytes)` for dirty-rect overlay updates.
pub type OverlayPatch = (u16, u16, u16, u16, Vec<u8>);

pub(crate) enum PendingCpuPixels {
    Full {
        content: Vec<u8>,
        presented: Vec<u8>,
    },
    OverlayPatches(Vec<OverlayPatch>),
}

/// Completed candidate CPU frame waiting for host presentation confirmation.
pub(crate) struct PendingCpuFrame {
    pub(crate) staged: StagedFrame,
    pub(crate) pixels: PendingCpuPixels,
    pub(crate) commit: CommitStats,
}

#[allow(dead_code)]
pub(crate) fn _assert_metrics_used(_: &RenderMetrics) {}

/// Walk `nodes` sorted by `(z_order, id)` maintaining the exact same transform stack as
/// `cpu_renderer.rs` and `gpu_ops.rs` (push on `Transform`, `ClipRect`, `ClipPath`, `Layer`,
/// `Mask`; `Style`, `PixelCenters`, and `IntegerScreenGlyphs` do not push; pop on `Restore`).
pub fn compute_effective_transforms(
    nodes: &[&DrawNode],
    spatials: &BTreeMap<u32, Mat2D>,
) -> BTreeMap<u64, Mat2D> {
    let mut out = BTreeMap::new();
    let mut stack: Vec<Mat2D> = Vec::new();
    let mut top = Mat2D::identity();

    for &node in nodes {
        let sp = spatials.get(&node.spatial_id).copied().unwrap_or_default();
        out.insert(node.id, top.multiply(sp));
        match &node.op {
            DrawOp::Transform(m) => {
                stack.push(top);
                top = top.multiply(*m);
            }
            DrawOp::ClipRect(_)
            | DrawOp::ClipPath { .. }
            | DrawOp::Layer { .. }
            | DrawOp::Mask { .. } => {
                stack.push(top);
            }
            DrawOp::Restore => {
                if let Some(prev) = stack.pop() {
                    top = prev;
                }
            }
            _ => {}
        }
    }
    out
}

fn segs_bbox(segs: &[PathSeg]) -> Option<Rect> {
    let mut x0 = f64::INFINITY;
    let mut y0 = f64::INFINITY;
    let mut x1 = f64::NEG_INFINITY;
    let mut y1 = f64::NEG_INFINITY;
    let mut has = false;
    let mut push = |x: f64, y: f64| {
        if x.is_finite() && y.is_finite() {
            x0 = x0.min(x);
            y0 = y0.min(y);
            x1 = x1.max(x);
            y1 = y1.max(y);
            has = true;
        }
    };
    for seg in segs {
        match *seg {
            PathSeg::Move { x, y } | PathSeg::Line { x, y } => push(x, y),
            PathSeg::Cubic {
                x1: cx1,
                y1: cy1,
                x2: cx2,
                y2: cy2,
                x,
                y,
            } => {
                push(cx1, cy1);
                push(cx2, cy2);
                push(x, y);
            }
            PathSeg::Close => {}
        }
    }
    has.then(|| Rect::new(x0, y0, (x1 - x0).max(0.0), (y1 - y0).max(0.0)))
}

fn union_finite_extents(a: Rect, b: Rect) -> Rect {
    let x0 = a.x.min(b.x);
    let y0 = a.y.min(b.y);
    let x1 = a.right().max(b.right());
    let y1 = a.bottom().max(b.bottom());
    Rect::new(x0, y0, (x1 - x0).max(0.0), (y1 - y0).max(0.0))
}

fn op_local_bounds_opt(op: &DrawOp) -> Option<Rect> {
    match op {
        DrawOp::FillRect { rect, .. }
        | DrawOp::GradientRect { rect, .. }
        | DrawOp::RadialGradientRect { rect, .. }
        | DrawOp::PatternRect { rect, .. }
        | DrawOp::Image { rect, .. }
        | DrawOp::BitmapGlyph { rect, .. } => (!rect.is_empty()).then_some(*rect),
        DrawOp::StrokeRect { rect, stroke_w, .. }
        | DrawOp::RectangleDashedPath { rect, stroke_w, .. } => {
            (!rect.is_empty()
                || (*stroke_w > 0.0 && rect.is_finite() && rect.w >= 0.0 && rect.h >= 0.0))
                .then_some(*rect)
        }
        DrawOp::Tile { rect, rx, ry, .. } => {
            if rect.is_empty() || *rx == 0 || *ry == 0 {
                None
            } else {
                Some(Rect::new(
                    rect.x,
                    rect.y,
                    rect.w * f64::from(*rx),
                    rect.h * f64::from(*ry),
                ))
            }
        }
        DrawOp::ChartTile { rect, bars, .. } => {
            let mut acc = *rect;
            for bar in bars {
                acc = acc.union(bar.rect);
            }
            (!acc.is_empty()).then_some(acc)
        }
        DrawOp::ImageRow {
            x,
            y,
            item_w,
            item_h,
            gap,
            images,
        } => {
            if images.is_empty() || *item_w <= 0.0 || *item_h <= 0.0 {
                None
            } else {
                let n = images.len() as f64;
                Some(Rect::new(
                    *x,
                    *y,
                    n * item_w + (n - 1.0) * gap.max(0.0),
                    *item_h,
                ))
            }
        }
        DrawOp::ImageFrame { x, y, w, h, .. } => {
            let r = Rect::new(*x, *y, *w, *h);
            (!r.is_empty()).then_some(r)
        }
        DrawOp::TextRule {
            x0,
            y0,
            x1,
            y1,
            thickness,
            ..
        } => {
            let pad = thickness.abs().max(1.0);
            let min_x = x0.min(*x1);
            let min_y = y0.min(*y1);
            Some(Rect::new(
                min_x - pad,
                min_y - pad,
                (x0 - x1).abs() + 2.0 * pad,
                (y0 - y1).abs() + 2.0 * pad,
            ))
        }
        DrawOp::Path {
            is_stroke: true,
            segs,
            ..
        }
        | DrawOp::OutlinedPath { segs, .. }
        | DrawOp::DashedPath { segs, .. } => segs_bbox(segs),
        DrawOp::Path {
            is_stroke: false,
            segs,
            ..
        } => segs_bbox(segs).filter(|r| !r.is_empty()),
        DrawOp::Glyphs {
            font_size, glyphs, ..
        } => {
            if glyphs.is_empty() || *font_size <= 0.0 {
                None
            } else {
                let mut x0 = f64::INFINITY;
                let mut y0 = f64::INFINITY;
                let mut x1 = f64::NEG_INFINITY;
                let mut y1 = f64::NEG_INFINITY;
                for g in glyphs {
                    if g.x.is_finite() && g.y.is_finite() {
                        x0 = x0.min(g.x);
                        y0 = y0.min(g.y);
                        x1 = x1.max(g.x);
                        y1 = y1.max(g.y);
                    }
                }
                if x1 >= x0 {
                    let pad_x = font_size * 1.25;
                    let pad_top = font_size * 1.5;
                    let pad_bot = font_size * 0.75;
                    Some(Rect::new(
                        x0 - pad_x,
                        y0 - pad_top,
                        (x1 - x0) + 2.0 * pad_x,
                        (y1 - y0) + pad_top + pad_bot,
                    ))
                } else {
                    None
                }
            }
        }
        _ => None,
    }
}

fn op_stroke_width(op: &DrawOp) -> f64 {
    match op {
        DrawOp::StrokeRect { stroke_w, .. }
        | DrawOp::OutlinedPath { stroke_w, .. }
        | DrawOp::DashedPath { stroke_w, .. }
        | DrawOp::RectangleDashedPath { stroke_w, .. } => stroke_w.max(0.0),
        DrawOp::Path {
            is_stroke: true,
            stroke_w,
            ..
        } => stroke_w.max(0.0),
        DrawOp::TextRule { thickness, .. } => thickness.max(0.0),
        DrawOp::ImageFrame { border_w, .. } => border_w.max(0.0),
        DrawOp::ChartTile { .. } => 1.0,
        _ => 0.0,
    }
}

/// Exact device-space dirty bbox for `node` under `effective_mat`, preserving degenerate
/// horizontal/vertical stroked paths and rules before expanding by stroke/AA outset.
pub fn node_effective_dirty_rect(node: &DrawNode, effective_mat: Mat2D) -> Rect {
    let op_b = op_local_bounds_opt(&node.op);
    let stroke_w = op_stroke_width(&node.op);
    let local = match (node.bounds.is_empty(), op_b) {
        (true, Some(b)) => b,
        (false, Some(b)) => union_finite_extents(node.bounds, b),
        (false, None) => node.bounds,
        (true, None) => {
            if stroke_w > 0.0
                && node.bounds.is_finite()
                && node.bounds.w >= 0.0
                && node.bounds.h >= 0.0
                && (node.bounds.w > 0.0 || node.bounds.h > 0.0)
            {
                node.bounds
            } else {
                return Rect::new(0.0, 0.0, 0.0, 0.0);
            }
        }
    };
    if !local.is_finite() || (stroke_w <= 0.0 && local.is_empty()) {
        return Rect::new(0.0, 0.0, 0.0, 0.0);
    }
    let bb = transform_rect_bbox(effective_mat, local);
    let sx = (effective_mat.a * effective_mat.a + effective_mat.b * effective_mat.b).sqrt();
    let sy = (effective_mat.c * effective_mat.c + effective_mat.d * effective_mat.d).sqrt();
    let max_scale = sx.max(sy);
    let outset = if stroke_w > 0.0 {
        stroke_w * max_scale + 4.0
    } else {
        4.0
    };
    Rect::new(
        bb.x - outset,
        bb.y - outset,
        bb.w + 2.0 * outset,
        bb.h + 2.0 * outset,
    )
}

/// Compute non-overlapping pixel dirty rects covering both `prev` and `next` overlay lists.
pub(crate) fn compute_overlay_dirty_rects(
    prev: &[OverlayItem],
    next: &[OverlayItem],
    canvas_w: u16,
    canvas_h: u16,
) -> Vec<[u16; 4]> {
    let canvas = Rect::new(0.0, 0.0, f64::from(canvas_w), f64::from(canvas_h));
    let mut rects: Vec<[u16; 4]> = Vec::new();
    for ov in prev.iter().chain(next.iter()) {
        if ov.rect.is_empty() || ov.color.a == 0 {
            continue;
        }
        if let Some(clamped) = clamp_pixel_bbox(ov.rect, canvas) {
            rects.push(clamped);
        }
    }
    if rects.is_empty() {
        return rects;
    }
    if rects.len() > 64 {
        let mut x0 = rects[0][0];
        let mut y0 = rects[0][1];
        let mut x1 = rects[0][0].saturating_add(rects[0][2]);
        let mut y1 = rects[0][1].saturating_add(rects[0][3]);
        for &[rx, ry, rw, rh] in &rects[1..] {
            x0 = x0.min(rx);
            y0 = y0.min(ry);
            x1 = x1.max(rx.saturating_add(rw));
            y1 = y1.max(ry.saturating_add(rh));
        }
        return vec![[x0, y0, x1 - x0, y1 - y0]];
    }

    // Merge overlapping or touching rects until fixed point so each pixel is patched at most once.
    let mut merged = true;
    while merged {
        merged = false;
        let mut i = 0;
        while i < rects.len() {
            let mut j = i + 1;
            while j < rects.len() {
                let a = rects[i];
                let b = rects[j];
                let ax1 = a[0].saturating_add(a[2]);
                let ay1 = a[1].saturating_add(a[3]);
                let bx1 = b[0].saturating_add(b[2]);
                let by1 = b[1].saturating_add(b[3]);
                if a[0] <= bx1 && b[0] <= ax1 && a[1] <= by1 && b[1] <= ay1 {
                    let nx0 = a[0].min(b[0]);
                    let ny0 = a[1].min(b[1]);
                    let nx1 = ax1.max(bx1);
                    let ny1 = ay1.max(by1);
                    rects[i] = [nx0, ny0, nx1 - nx0, ny1 - ny0];
                    rects.swap_remove(j);
                    merged = true;
                } else {
                    j += 1;
                }
            }
            i += 1;
        }
    }
    rects
}

/// Extract clean background patches for `rects` from `content_rgba`, composite `overlays` only
/// inside those rects, and return `(patches, copied_bytes_during_stage)`.
pub(crate) fn stage_overlay_patches(
    content_rgba: &[u8],
    canvas_w: u16,
    rects: &[[u16; 4]],
    overlays: &[OverlayItem],
) -> (Vec<OverlayPatch>, u64) {
    let canvas_stride = usize::from(canvas_w) * 4;
    let mut patches = Vec::with_capacity(rects.len());
    let mut bytes = 0u64;
    for &[rx, ry, rw, rh] in rects {
        let patch_stride = usize::from(rw) * 4;
        let patch_len = patch_stride * usize::from(rh);
        let mut patch = vec![0u8; patch_len];
        for row in 0..usize::from(rh) {
            let src_off = (usize::from(ry) + row) * canvas_stride + usize::from(rx) * 4;
            let dst_off = row * patch_stride;
            patch[dst_off..dst_off + patch_stride]
                .copy_from_slice(&content_rgba[src_off..src_off + patch_stride]);
        }
        composite_overlays_in_rect(&mut patch, rx, ry, rw, rh, overlays);
        bytes = bytes.saturating_add(patch_len as u64);
        patches.push((rx, ry, rw, rh, patch));
    }
    (patches, bytes)
}

/// Alpha-blend overlays clipped to patch `[ox, oy, pw, ph]` onto straight RGBA8 `patch`.
pub(crate) fn composite_overlays_in_rect(
    patch: &mut [u8],
    ox: u16,
    oy: u16,
    pw: u16,
    ph: u16,
    overlays: &[OverlayItem],
) {
    let px0 = i32::from(ox);
    let py0 = i32::from(oy);
    let px1 = px0 + i32::from(pw);
    let py1 = py0 + i32::from(ph);
    let stride = usize::from(pw) * 4;
    for ov in overlays {
        if ov.rect.is_empty() || ov.color.a == 0 {
            continue;
        }
        let x0 = (ov.rect.x.floor() as i32).max(px0);
        let y0 = (ov.rect.y.floor() as i32).max(py0);
        let x1 = (ov.rect.right().ceil() as i32).min(px1);
        let y1 = (ov.rect.bottom().ceil() as i32).min(py1);
        if x1 <= x0 || y1 <= y0 {
            continue;
        }
        let sa = f64::from(ov.color.a) / 255.0;
        let inv = 1.0 - sa;
        let sr = f64::from(ov.color.r);
        let sg = f64::from(ov.color.g);
        let sb = f64::from(ov.color.b);
        for y in y0..y1 {
            let row = (y - py0) as usize * stride;
            for x in x0..x1 {
                let i = row + (x - px0) as usize * 4;
                patch[i] = (sr * sa + f64::from(patch[i]) * inv).round().clamp(0.0, 255.0) as u8;
                patch[i + 1] = (sg * sa + f64::from(patch[i + 1]) * inv)
                    .round()
                    .clamp(0.0, 255.0) as u8;
                patch[i + 2] = (sb * sa + f64::from(patch[i + 2]) * inv)
                    .round()
                    .clamp(0.0, 255.0) as u8;
                patch[i + 3] = ((sa + (f64::from(patch[i + 3]) / 255.0) * inv) * 255.0)
                    .round()
                    .clamp(0.0, 255.0) as u8;
            }
        }
    }
}

/// Apply staged overlay patches into the full presented RGBA8 buffer; returns bytes copied.
pub(crate) fn apply_overlay_patches(
    presented_rgba: &mut [u8],
    canvas_w: u16,
    patches: &[OverlayPatch],
) -> u64 {
    let canvas_stride = usize::from(canvas_w) * 4;
    let mut copied = 0u64;
    for (rx, ry, rw, rh, patch) in patches {
        let patch_stride = usize::from(*rw) * 4;
        for row in 0..usize::from(*rh) {
            let dst_off = (usize::from(*ry) + row) * canvas_stride + usize::from(*rx) * 4;
            let src_off = row * patch_stride;
            presented_rgba[dst_off..dst_off + patch_stride]
                .copy_from_slice(&patch[src_off..src_off + patch_stride]);
        }
        copied = copied.saturating_add(patch.len() as u64);
    }
    copied
}
