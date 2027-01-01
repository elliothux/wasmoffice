//! Effective transform stack, tight dirty-rect bounds, dirty-rect overlay patching,
//! and outcome/stats types for `WindowedPlayer`.

use std::collections::{BTreeMap, BTreeSet};

use serde::{Deserialize, Serialize};

use crate::asset_store::{AssetStats, RenderMetrics};
use crate::cpu_ops::transform_rect_bbox;
use crate::glyph_cache::GlyphCacheStats;
use crate::player_index::StagedLocalDelta;
pub(crate) use crate::player_overlay::{
    apply_overlay_patches, composite_overlays_in_rect, compute_overlay_dirty_rects,
    stage_overlay_patches, stage_partial_presented_patches,
};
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
        /// Nodes actually passed to a sort algorithm (`0` on linear merges, removals-only, `NoOp`, or `OverlayOnly`).
        sorted_nodes: u32,
        prepare_visited_nodes: u32,
        /// Draw-order membership mutations (insert, remove, or z-order change) or full-shadow sort inputs.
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
        /// Nodes actually passed to a sort algorithm (`0` on linear merges, removals-only, `NoOp`, or `OverlayOnly`).
        sorted_nodes: u32,
        prepare_visited_nodes: u32,
        /// Draw-order membership mutations (insert, remove, or z-order change) or full-shadow sort inputs.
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

impl CommitStats {
    pub(crate) const fn zero(overlay_only: bool) -> Self {
        Self {
            redrawn_pixels: 0,
            gpu_redrawn_pixels: 0,
            copied_bytes: 0,
            visited_nodes: 0,
            sorted_nodes: 0,
            prepare_visited_nodes: 0,
            dirty_sorted_nodes: 0,
            raster_visited_nodes: 0,
            dirty_tiles: 0,
            overlay_only,
            peak_mask_bytes: 0,
            peak_staging_bytes: 0,
            peak_alloc_bytes: 0,
        }
    }

    pub(crate) const fn to_ready(
        &self,
        generation: u64,
        doc_version: u64,
        resident_nodes: usize,
        total_tiles: u32,
    ) -> StageRenderOutcome {
        StageRenderOutcome::Ready {
            generation,
            doc_version,
            resident_nodes,
            dirty_tiles: self.dirty_tiles,
            total_tiles,
            redrawn_pixels: self.redrawn_pixels,
            gpu_redrawn_pixels: self.gpu_redrawn_pixels,
            copied_bytes: self.copied_bytes,
            visited_nodes: self.visited_nodes,
            sorted_nodes: self.sorted_nodes,
            prepare_visited_nodes: self.prepare_visited_nodes,
            dirty_sorted_nodes: self.dirty_sorted_nodes,
            raster_visited_nodes: self.raster_visited_nodes,
            overlay_only: self.overlay_only,
            peak_mask_bytes: self.peak_mask_bytes,
            peak_staging_bytes: self.peak_staging_bytes,
            peak_alloc_bytes: self.peak_alloc_bytes,
        }
    }
}

/// Staged content scene tables boxed so `OverlayOnly` and `NoOp` stay tiny on the stack.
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
    pub(crate) frame_required_resources: Vec<ResourceRef>,
}

/// Staged scene tables; overlay-only and local-delta paths skip cloning retained maps.
pub(crate) enum StagedTables {
    NoOp,
    OverlayOnly(Vec<OverlayItem>),
    LocalDelta(Box<StagedLocalDelta>),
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
            StagedTables::NoOp | StagedTables::OverlayOnly(_) => current_len,
            StagedTables::LocalDelta(delta) => delta.next_resident_nodes,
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
    NoOp,
    Full {
        content: Vec<u8>,
        presented: Vec<u8>,
    },
    PartialTiles {
        content_tiles: Vec<OverlayPatch>,
        /// `None` when overlays are unchanged and do not intersect any dirty tile
        /// (commit copies `content_tiles` into BOTH `presented_content_rgba` and `presented_rgba`),
        /// or `Some(patches)` containing merged dirty-tile + dirty-overlay presented patches.
        presented_patches: Option<Vec<OverlayPatch>>,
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

/// Walk `nodes` sorted by `(z_order, id)` maintaining the exact transform and style stack of
/// `cpu_renderer.rs` (push on `Transform`, `ClipRect`, `ClipPath`, `Layer`, `Mask`; `Style`,
/// `PixelCenters`, and `IntegerScreenGlyphs` mutate in place; pop on `Restore`).
pub(crate) fn compute_effective_states(
    nodes: &[&DrawNode],
    spatials: &BTreeMap<u32, Mat2D>,
    styles: &BTreeMap<u32, StyleSpec>,
) -> BTreeMap<u64, (Mat2D, StyleSpec)> {
    let mut out = BTreeMap::new();
    let mut stack: Vec<(Mat2D, StyleSpec)> = Vec::new();
    let mut top = Mat2D::identity();
    let mut cur_style = StyleSpec::default();
    for &node in nodes {
        let sp = spatials.get(&node.spatial_id).copied().unwrap_or_default();
        let eff_style = styles.get(&node.style_id).copied().unwrap_or(cur_style);
        out.insert(node.id, (top.multiply(sp), eff_style));
        match &node.op {
            DrawOp::Transform(m) => {
                stack.push((top, cur_style));
                top = top.multiply(*m);
            }
            DrawOp::ClipRect(_)
            | DrawOp::ClipPath { .. }
            | DrawOp::Layer { .. }
            | DrawOp::Mask { .. } => stack.push((top, cur_style)),
            DrawOp::Style {
                fill_alpha,
                stroke_alpha,
                blend_mode,
            } => {
                cur_style.fill_alpha = *fill_alpha;
                cur_style.stroke_alpha = *stroke_alpha;
                cur_style.blend_mode = *blend_mode;
            }
            DrawOp::Restore => {
                if let Some((pm, ps)) = stack.pop() {
                    top = pm;
                    cur_style = ps;
                }
            }
            _ => {}
        }
    }
    out
}

/// Walk `nodes` sorted by `(z_order, id)` returning each node's effective canvas transform.
pub fn compute_effective_transforms(
    nodes: &[&DrawNode],
    spatials: &BTreeMap<u32, Mat2D>,
) -> BTreeMap<u64, Mat2D> {
    let empty = BTreeMap::new();
    compute_effective_states(nodes, spatials, &empty)
        .into_iter()
        .map(|(id, (m, _))| (id, m))
        .collect()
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

const HUGE_DIRTY_RECT: Rect = Rect::new(-1.0e9, -1.0e9, 2.0e9, 2.0e9);

/// Exact device-space dirty bbox for `node` under `effective_mat` and effective `style`,
/// accounting for miter limit, square caps, 2x2 spectral norm (scale/rotation/shear), and
/// preserving degenerate horizontal/vertical stroked paths and rules.
pub fn node_effective_dirty_rect_with_style(
    node: &DrawNode,
    effective_mat: Mat2D,
    style: &StyleSpec,
) -> Rect {
    let op_b = op_local_bounds_opt(&node.op);
    let w = op_stroke_width(&node.op);
    let local = match (node.bounds.is_empty(), op_b) {
        (true, Some(b)) => b,
        (false, Some(b)) => union_finite_extents(node.bounds, b),
        (false, None) => node.bounds,
        (true, None) => {
            if w > 0.0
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
    if !local.is_finite() || (w <= 0.0 && local.is_empty()) {
        return Rect::new(0.0, 0.0, 0.0, 0.0);
    }
    let bb = transform_rect_bbox(effective_mat, local);
    if !bb.is_finite() {
        return HUGE_DIRTY_RECT;
    }
    let outset = if w > 0.0 {
        let miter_limit = if style.miter_limit.is_finite() {
            style.miter_limit.max(1.0)
        } else {
            10.0
        };
        let join_mult = match style.join {
            1 | 2 => 0.5,
            _ => 0.5 * miter_limit,
        };
        let cap_mult = match style.cap {
            2 => 0.5 * std::f64::consts::SQRT_2,
            _ => 0.5,
        };
        let local_outset = w * join_mult.max(cap_mult);
        let m = effective_mat;
        let (a2, b2, c2, d2) = (m.a * m.a, m.b * m.b, m.c * m.c, m.d * m.d);
        let p = a2 + b2 + c2 + d2;
        let diff = (a2 + b2) - (c2 + d2);
        let cross = m.a * m.c + m.b * m.d;
        let q = diff * diff + 4.0 * cross * cross;
        let sigma_max = (0.5 * (p + q.sqrt())).sqrt();
        local_outset * sigma_max + 4.0
    } else {
        4.0
    };
    if !outset.is_finite() {
        return HUGE_DIRTY_RECT;
    }
    let res = Rect::new(
        bb.x - outset,
        bb.y - outset,
        bb.w + 2.0 * outset,
        bb.h + 2.0 * outset,
    );
    if res.is_finite() { res } else { HUGE_DIRTY_RECT }
}

/// Exact device-space dirty bbox for `node` under `effective_mat` using `StyleSpec::default()`.
pub fn node_effective_dirty_rect(node: &DrawNode, effective_mat: Mat2D) -> Rect {
    node_effective_dirty_rect_with_style(node, effective_mat, &StyleSpec::default())
}
