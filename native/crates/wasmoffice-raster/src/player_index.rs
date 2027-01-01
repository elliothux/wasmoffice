//! Persistent `(z_order, id)` draw order, tile-bucket node index, and `O(Δ)` local-delta
//! preparation/commit helpers for `WindowedPlayer`.

use std::collections::{BTreeMap, BTreeSet};

use vello_common::color::AlphaColor;

use crate::asset_store::{AssetStore, RenderMetrics, SceneView};
use crate::cpu_ops::clamp_pixel_bbox;
use crate::cpu_renderer::render_region_cpu;
use crate::error::RasterError;
use crate::player::TILE_SIZE;
use crate::player_dirty::{
    ApplyOutcome, OverlayPatch, PendingCpuPixels, StagedContent, compute_effective_states,
    node_effective_dirty_rect_with_style, stage_partial_presented_patches, validate_overlay_items,
};
use crate::wosc::*;

/// Nodes covering more than this many tiles are indexed in `global_nodes` instead of per-tile.
pub(crate) const MAX_INDEXED_NODE_TILES: usize = 16;

#[derive(Debug, Clone)]
pub(crate) enum NodeTileFootprint {
    Tiles(Vec<(u32, u32)>),
    Global,
}

impl NodeTileFootprint {
    #[cfg(test)]
    #[allow(dead_code)]
    pub(crate) fn covers_tile(&self, tile: (u32, u32)) -> bool {
        match self {
            Self::Global => true,
            Self::Tiles(tiles) => tiles.contains(&tile),
        }
    }
}

/// Staged local content delta avoiding full-scene map clones, sorts, and scans.
pub(crate) struct StagedLocalDelta {
    pub(crate) node_upserts: BTreeMap<u64, DrawNode>,
    pub(crate) node_removals: BTreeSet<u64>,
    pub(crate) upsert_footprints: BTreeMap<u64, NodeTileFootprint>,
    pub(crate) upsert_tile_nodes: BTreeMap<(u32, u32), BTreeSet<(i32, u64)>>,
    pub(crate) upsert_global_nodes: BTreeSet<(i32, u64)>,
    pub(crate) overlays: Option<Vec<OverlayItem>>,
    pub(crate) ref_deltas: BTreeMap<ResourceRef, isize>,
    pub(crate) glyph_deltas: BTreeMap<(u64, u64, u32), isize>,
    pub(crate) added_refs: BTreeSet<ResourceRef>,
    pub(crate) removed_refs: BTreeSet<ResourceRef>,
    pub(crate) extra_pinned_refs: BTreeSet<ResourceRef>,
    pub(crate) added_glyphs: BTreeSet<(u64, u64, u32)>,
    pub(crate) removed_glyphs: BTreeSet<(u64, u64, u32)>,
    pub(crate) touched_images: BTreeSet<(u64, u64)>,
    pub(crate) next_resident_nodes: usize,
}

/// Persistent scene index kept in exact sync with committed `WindowedPlayer` tables.
#[derive(Default)]
pub(crate) struct SceneIndex {
    pub(crate) sorted_order: BTreeSet<(i32, u64)>,
    pub(crate) state_op_count: usize,
    pub(crate) node_tiles: BTreeMap<u64, NodeTileFootprint>,
    pub(crate) tile_nodes: BTreeMap<(u32, u32), BTreeSet<(i32, u64)>>,
    pub(crate) global_nodes: BTreeSet<(i32, u64)>,
    pub(crate) active_ref_counts: BTreeMap<ResourceRef, usize>,
    pub(crate) active_glyph_counts: BTreeMap<(u64, u64, u32), usize>,
    pub(crate) active_image_bytes: usize,
    /// Refs pinned solely via the latest frame's `required_resources` (node refcount == 0).
    pub(crate) extra_pinned_refs: BTreeSet<ResourceRef>,
}

/// Compute the inclusive `[tx0, ty0, tx1, ty1]` tile range covered by `rect` clipped to canvas.
pub(crate) fn rect_tile_range(
    rect: Rect,
    canvas_w: u16,
    canvas_h: u16,
) -> Option<(u32, u32, u32, u32)> {
    let canvas = Rect::new(0.0, 0.0, f64::from(canvas_w), f64::from(canvas_h));
    let [x, y, w, h] = clamp_pixel_bbox(rect, canvas)?;
    let ts = u32::from(TILE_SIZE);
    let tx0 = u32::from(x) / ts;
    let ty0 = u32::from(y) / ts;
    let tx1 = (u32::from(x) + u32::from(w) - 1) / ts;
    let ty1 = (u32::from(y) + u32::from(h) - 1) / ts;
    Some((tx0, ty0, tx1, ty1))
}

pub(crate) fn mark_rect_tiles(
    rect: Rect,
    canvas_w: u16,
    canvas_h: u16,
    tiles: &mut BTreeSet<(u32, u32)>,
) {
    let Some((tx0, ty0, tx1, ty1)) = rect_tile_range(rect, canvas_w, canvas_h) else {
        return;
    };
    for ty in ty0..=ty1 {
        for tx in tx0..=tx1 {
            tiles.insert((tx, ty));
        }
    }
}

pub(crate) fn node_tile_footprint(
    node: &DrawNode,
    effective_mat: Mat2D,
    style: &StyleSpec,
    canvas_w: u16,
    canvas_h: u16,
) -> NodeTileFootprint {
    let rect = node_effective_dirty_rect_with_style(node, effective_mat, style);
    let Some((tx0, ty0, tx1, ty1)) = rect_tile_range(rect, canvas_w, canvas_h) else {
        return NodeTileFootprint::Tiles(Vec::new());
    };
    let nx = (tx1 - tx0 + 1) as usize;
    let ny = (ty1 - ty0 + 1) as usize;
    if nx.saturating_mul(ny) > MAX_INDEXED_NODE_TILES {
        return NodeTileFootprint::Global;
    }
    let mut tiles = Vec::with_capacity(nx * ny);
    for ty in ty0..=ty1 {
        for tx in tx0..=tx1 {
            tiles.push((tx, ty));
        }
    }
    NodeTileFootprint::Tiles(tiles)
}

fn collect_node_unique_refs(node: &DrawNode) -> BTreeSet<ResourceRef> {
    let mut refs: BTreeSet<ResourceRef> = node.resource_refs.iter().copied().collect();
    AssetStore::collect_op_resource_refs(&node.op, &mut refs);
    refs
}

fn collect_node_unique_glyphs(node: &DrawNode) -> BTreeSet<(u64, u64, u32)> {
    let mut glyphs = BTreeSet::new();
    AssetStore::collect_op_active_glyphs(&node.op, &mut glyphs);
    glyphs
}

pub(crate) fn can_use_local_delta(state_op_count: usize, is_reset: bool, ops: &[SceneDeltaOp]) -> bool {
    if is_reset || state_op_count > 0 || ops.is_empty() {
        return false;
    }
    ops.iter().all(|op| match op {
        SceneDeltaOp::InsertNode(n) | SceneDeltaOp::UpdateNode(n) => !n.op.is_state_op(),
        SceneDeltaOp::RemoveNode(_) | SceneDeltaOp::UpdateOverlay(_) => true,
        _ => false,
    })
}

pub(crate) struct LocalDeltaOutput {
    pub(crate) delta: StagedLocalDelta,
    pub(crate) dirty_tiles: BTreeSet<(u32, u32)>,
    pub(crate) prepare_visited_nodes: u32,
    pub(crate) dirty_sorted_nodes: u32,
}

#[allow(clippy::too_many_arguments)]
pub(crate) fn prepare_local_delta(
    nodes: &BTreeMap<u64, DrawNode>,
    spatials: &BTreeMap<u32, Mat2D>,
    clips: &BTreeMap<u32, ClipSpec>,
    styles: &BTreeMap<u32, StyleSpec>,
    index: &SceneIndex,
    assets: &AssetStore,
    canvas_w: u16,
    canvas_h: u16,
    frame: &SceneFrame,
) -> Result<LocalDeltaOutput, ApplyOutcome> {
    let mut node_upserts: BTreeMap<u64, DrawNode> = BTreeMap::new();
    let mut node_removals: BTreeSet<u64> = BTreeSet::new();
    let mut overlays: Option<Vec<OverlayItem>> = None;

    for op in frame.ops() {
        match op {
            SceneDeltaOp::InsertNode(node) => {
                let exists_live = nodes.contains_key(&node.id) && !node_removals.contains(&node.id);
                if exists_live || node_upserts.contains_key(&node.id) {
                    return Err(ApplyOutcome::Rejected {
                        reason: format!("duplicate InsertNode id={}", node.id),
                    });
                }
                node_removals.remove(&node.id);
                node_upserts.insert(node.id, node.clone());
            }
            SceneDeltaOp::UpdateNode(node) => {
                let exists = node_upserts.contains_key(&node.id)
                    || (nodes.contains_key(&node.id) && !node_removals.contains(&node.id));
                if !exists {
                    return Err(ApplyOutcome::Rejected {
                        reason: format!("UpdateNode missing id={}", node.id),
                    });
                }
                node_upserts.insert(node.id, node.clone());
            }
            SceneDeltaOp::RemoveNode(id) => {
                if node_upserts.remove(id).is_some() {
                    if nodes.contains_key(id) {
                        node_removals.insert(*id);
                    }
                } else if nodes.contains_key(id) && !node_removals.contains(id) {
                    node_removals.insert(*id);
                } else {
                    return Err(ApplyOutcome::Rejected {
                        reason: format!("RemoveNode missing id={id}"),
                    });
                }
            }
            SceneDeltaOp::UpdateOverlay(items) => {
                validate_overlay_items(items)?;
                overlays = Some(items.clone());
            }
            _ => unreachable!("can_use_local_delta filtered ops"),
        }
    }

    let mut missing = Vec::new();
    for &r in frame.required_resources() {
        if !assets.has_resource(r) && !missing.contains(&r) {
            missing.push(r);
        }
    }

    let mut ref_deltas: BTreeMap<ResourceRef, isize> = BTreeMap::new();
    let mut glyph_deltas: BTreeMap<(u64, u64, u32), isize> = BTreeMap::new();
    let mut touched_images: BTreeSet<(u64, u64)> = BTreeSet::new();
    let mut upsert_footprints: BTreeMap<u64, NodeTileFootprint> = BTreeMap::new();
    let mut upsert_tile_nodes: BTreeMap<(u32, u32), BTreeSet<(i32, u64)>> = BTreeMap::new();
    let mut upsert_global_nodes: BTreeSet<(i32, u64)> = BTreeSet::new();
    let mut dirty_tiles = BTreeSet::new();
    let mut dirty_sorted_nodes = 0u32;
    let mut next_resident_nodes = nodes.len();

    for &id in &node_removals {
        if let Some(old) = nodes.get(&id) {
            next_resident_nodes = next_resident_nodes.saturating_sub(1);
            dirty_sorted_nodes = dirty_sorted_nodes.saturating_add(1);
            for r in collect_node_unique_refs(old) {
                *ref_deltas.entry(r).or_insert(0) -= 1;
            }
            for g in collect_node_unique_glyphs(old) {
                *glyph_deltas.entry(g).or_insert(0) -= 1;
            }
            let old_mat = spatials.get(&old.spatial_id).copied().unwrap_or_default();
            let old_style = styles.get(&old.style_id).copied().unwrap_or_default();
            mark_rect_tiles(
                node_effective_dirty_rect_with_style(old, old_mat, &old_style),
                canvas_w,
                canvas_h,
                &mut dirty_tiles,
            );
        }
    }

    for (&id, new_node) in &node_upserts {
        if new_node.spatial_id != 0 && !spatials.contains_key(&new_node.spatial_id) {
            return Err(ApplyOutcome::Rejected {
                reason: format!(
                    "node {} dangling spatial_id={}",
                    new_node.id, new_node.spatial_id
                ),
            });
        }
        if new_node.clip_id != 0 && !clips.contains_key(&new_node.clip_id) {
            return Err(ApplyOutcome::Rejected {
                reason: format!("node {} dangling clip_id={}", new_node.id, new_node.clip_id),
            });
        }
        if new_node.style_id != 0 && !styles.contains_key(&new_node.style_id) {
            return Err(ApplyOutcome::Rejected {
                reason: format!(
                    "node {} dangling style_id={}",
                    new_node.id, new_node.style_id
                ),
            });
        }

        let new_refs = collect_node_unique_refs(new_node);
        for &r in &new_refs {
            if r.kind == ResourceKind::Image {
                touched_images.insert((r.id, r.version));
            }
            if !assets.has_resource(r) && !missing.contains(&r) {
                missing.push(r);
            }
            *ref_deltas.entry(r).or_insert(0) += 1;
        }
        assets.collect_missing_for_op(&new_node.op, &mut missing);
        for g in collect_node_unique_glyphs(new_node) {
            *glyph_deltas.entry(g).or_insert(0) += 1;
        }

        if let Some(old) = nodes.get(&id) {
            if old.z_order != new_node.z_order {
                dirty_sorted_nodes = dirty_sorted_nodes.saturating_add(1);
            }
            for r in collect_node_unique_refs(old) {
                *ref_deltas.entry(r).or_insert(0) -= 1;
            }
            for g in collect_node_unique_glyphs(old) {
                *glyph_deltas.entry(g).or_insert(0) -= 1;
            }
            let old_mat = spatials.get(&old.spatial_id).copied().unwrap_or_default();
            let old_style = styles.get(&old.style_id).copied().unwrap_or_default();
            mark_rect_tiles(
                node_effective_dirty_rect_with_style(old, old_mat, &old_style),
                canvas_w,
                canvas_h,
                &mut dirty_tiles,
            );
        } else {
            next_resident_nodes = next_resident_nodes.saturating_add(1);
            dirty_sorted_nodes = dirty_sorted_nodes.saturating_add(1);
        }

        let new_mat = spatials
            .get(&new_node.spatial_id)
            .copied()
            .unwrap_or_default();
        let new_style = styles.get(&new_node.style_id).copied().unwrap_or_default();
        let fp = node_tile_footprint(new_node, new_mat, &new_style, canvas_w, canvas_h);
        let key = (new_node.z_order, id);
        match &fp {
            NodeTileFootprint::Tiles(ts) => {
                for &tile in ts {
                    dirty_tiles.insert(tile);
                    upsert_tile_nodes.entry(tile).or_default().insert(key);
                }
            }
            NodeTileFootprint::Global => {
                upsert_global_nodes.insert(key);
                mark_rect_tiles(
                    node_effective_dirty_rect_with_style(new_node, new_mat, &new_style),
                    canvas_w,
                    canvas_h,
                    &mut dirty_tiles,
                );
            }
        }
        upsert_footprints.insert(id, fp);
    }

    let mut next_active_image_bytes = index.active_image_bytes;
    let mut added_refs = BTreeSet::new();
    let mut removed_refs = BTreeSet::new();
    for (&r, &delta) in &ref_deltas {
        let old_cnt = index.active_ref_counts.get(&r).copied().unwrap_or(0);
        let new_cnt = (old_cnt as isize + delta).max(0) as usize;
        if old_cnt == 0 && new_cnt > 0 {
            added_refs.insert(r);
            if r.kind == ResourceKind::Image {
                next_active_image_bytes =
                    next_active_image_bytes.saturating_add(assets.image_byte_len(r));
            }
        } else if old_cnt > 0 && new_cnt == 0 {
            removed_refs.insert(r);
            if r.kind == ResourceKind::Image {
                next_active_image_bytes =
                    next_active_image_bytes.saturating_sub(assets.image_byte_len(r));
            }
        }
    }

    let mut extra_pinned_refs = BTreeSet::new();
    for &r in frame.required_resources() {
        let old_cnt = index.active_ref_counts.get(&r).copied().unwrap_or(0);
        let delta = ref_deltas.get(&r).copied().unwrap_or(0);
        let new_cnt = (old_cnt as isize + delta).max(0) as usize;
        if new_cnt == 0 && extra_pinned_refs.insert(r) && r.kind == ResourceKind::Image {
            touched_images.insert((r.id, r.version));
            next_active_image_bytes =
                next_active_image_bytes.saturating_add(assets.image_byte_len(r));
        }
    }

    let mut next_active_glyph_count = index.active_glyph_counts.len();
    let mut added_glyphs = BTreeSet::new();
    let mut removed_glyphs = BTreeSet::new();
    for (&g, &delta) in &glyph_deltas {
        let old_cnt = index.active_glyph_counts.get(&g).copied().unwrap_or(0);
        let new_cnt = (old_cnt as isize + delta).max(0) as usize;
        if old_cnt == 0 && new_cnt > 0 {
            added_glyphs.insert(g);
            next_active_glyph_count = next_active_glyph_count.saturating_add(1);
        } else if old_cnt > 0 && new_cnt == 0 {
            removed_glyphs.insert(g);
            next_active_glyph_count = next_active_glyph_count.saturating_sub(1);
        }
    }

    let budget = assets.budget();
    if next_active_image_bytes > budget.max_image_bytes {
        return Err(ApplyOutcome::Rejected {
            reason: format!(
                "active_image_budget_exceeded: active={next_active_image_bytes} > budget={}",
                budget.max_image_bytes
            ),
        });
    }
    if next_active_glyph_count > budget.max_glyph_entries {
        return Err(ApplyOutcome::Rejected {
            reason: format!(
                "active_glyph_budget_exceeded: active={next_active_glyph_count} > budget={}",
                budget.max_glyph_entries
            ),
        });
    }
    if !missing.is_empty() {
        return Err(ApplyOutcome::WaitingForResource { missing });
    }

    let prepare_visited_nodes = (node_upserts.len() + node_removals.len()) as u32;
    Ok(LocalDeltaOutput {
        delta: StagedLocalDelta {
            node_upserts,
            node_removals,
            upsert_footprints,
            upsert_tile_nodes,
            upsert_global_nodes,
            overlays,
            ref_deltas,
            glyph_deltas,
            added_refs,
            removed_refs,
            extra_pinned_refs,
            added_glyphs,
            removed_glyphs,
            touched_images,
            next_resident_nodes,
        },
        dirty_tiles,
        prepare_visited_nodes,
        dirty_sorted_nodes,
    })
}

impl SceneIndex {
    #[allow(clippy::too_many_arguments)]
    pub(crate) fn rebuild(
        &mut self,
        sorted_ids: &[u64],
        nodes: &BTreeMap<u64, DrawNode>,
        spatials: &BTreeMap<u32, Mat2D>,
        styles: &BTreeMap<u32, StyleSpec>,
        assets: &AssetStore,
        canvas_w: u16,
        canvas_h: u16,
        frame_required_resources: &[ResourceRef],
    ) {
        self.sorted_order.clear();
        self.state_op_count = 0;
        self.node_tiles.clear();
        self.tile_nodes.clear();
        self.global_nodes.clear();
        self.active_ref_counts.clear();
        self.active_glyph_counts.clear();
        self.active_image_bytes = 0;
        self.extra_pinned_refs.clear();

        let sorted: Vec<&DrawNode> = sorted_ids.iter().filter_map(|id| nodes.get(id)).collect();
        debug_assert_eq!(sorted.len(), nodes.len());
        let effective = compute_effective_states(&sorted, spatials, styles);

        for node in sorted {
            if node.op.is_state_op() {
                self.state_op_count += 1;
            }
            let (mat, style) = effective.get(&node.id).copied().unwrap_or_default();
            let fp = node_tile_footprint(node, mat, &style, canvas_w, canvas_h);
            self.insert_node(node.id, node.z_order, fp);
            for r in collect_node_unique_refs(node) {
                let entry = self.active_ref_counts.entry(r).or_insert(0);
                if *entry == 0 && r.kind == ResourceKind::Image {
                    self.active_image_bytes =
                        self.active_image_bytes.saturating_add(assets.image_byte_len(r));
                }
                *entry += 1;
            }
            for g in collect_node_unique_glyphs(node) {
                *self.active_glyph_counts.entry(g).or_insert(0) += 1;
            }
        }

        for &r in frame_required_resources {
            if !self.active_ref_counts.contains_key(&r) {
                self.extra_pinned_refs.insert(r);
            }
        }
    }

    pub(crate) fn insert_node(&mut self, id: u64, z_order: i32, fp: NodeTileFootprint) {
        let key = (z_order, id);
        self.sorted_order.insert(key);
        match &fp {
            NodeTileFootprint::Global => {
                self.global_nodes.insert(key);
            }
            NodeTileFootprint::Tiles(tiles) => {
                for &tile in tiles {
                    self.tile_nodes.entry(tile).or_default().insert(key);
                }
            }
        }
        self.node_tiles.insert(id, fp);
    }

    pub(crate) fn remove_node(&mut self, id: u64, z_order: i32) {
        let key = (z_order, id);
        self.sorted_order.remove(&key);
        if let Some(fp) = self.node_tiles.remove(&id) {
            match fp {
                NodeTileFootprint::Global => {
                    self.global_nodes.remove(&key);
                }
                NodeTileFootprint::Tiles(tiles) => {
                    for tile in tiles {
                        if let Some(bucket) = self.tile_nodes.get_mut(&tile) {
                            bucket.remove(&key);
                            if bucket.is_empty() {
                                self.tile_nodes.remove(&tile);
                            }
                        }
                    }
                }
            }
        }
    }

    pub(crate) fn apply_ref_and_glyph_deltas(
        &mut self,
        ref_deltas: &BTreeMap<ResourceRef, isize>,
        glyph_deltas: &BTreeMap<(u64, u64, u32), isize>,
        assets: &AssetStore,
    ) {
        for (&r, &delta) in ref_deltas {
            if delta == 0 {
                continue;
            }
            let old_cnt = self.active_ref_counts.get(&r).copied().unwrap_or(0);
            let new_cnt = (old_cnt as isize + delta).max(0) as usize;
            if old_cnt == 0 && new_cnt > 0 && r.kind == ResourceKind::Image {
                self.active_image_bytes =
                    self.active_image_bytes.saturating_add(assets.image_byte_len(r));
            } else if old_cnt > 0 && new_cnt == 0 && r.kind == ResourceKind::Image {
                self.active_image_bytes =
                    self.active_image_bytes.saturating_sub(assets.image_byte_len(r));
            }
            if new_cnt == 0 {
                self.active_ref_counts.remove(&r);
            } else {
                self.active_ref_counts.insert(r, new_cnt);
            }
        }
        for (&g, &delta) in glyph_deltas {
            if delta == 0 {
                continue;
            }
            let old_cnt = self.active_glyph_counts.get(&g).copied().unwrap_or(0);
            let new_cnt = (old_cnt as isize + delta).max(0) as usize;
            if new_cnt == 0 {
                self.active_glyph_counts.remove(&g);
            } else {
                self.active_glyph_counts.insert(g, new_cnt);
            }
        }
    }

    pub(crate) fn commit_local_delta(
        &mut self,
        mut delta: StagedLocalDelta,
        nodes: &mut BTreeMap<u64, DrawNode>,
        overlays: &mut Vec<OverlayItem>,
        assets: &mut AssetStore,
    ) -> Vec<(u64, u64)> {
        for id in delta.node_removals {
            if let Some(old) = nodes.remove(&id) {
                self.remove_node(old.id, old.z_order);
            }
        }
        for (id, new_node) in delta.node_upserts {
            let new_z = new_node.z_order;
            if let Some(old) = nodes.insert(id, new_node) {
                self.remove_node(old.id, old.z_order);
            }
            if let Some(fp) = delta.upsert_footprints.remove(&id) {
                self.insert_node(id, new_z, fp);
            }
        }
        self.apply_ref_and_glyph_deltas(&delta.ref_deltas, &delta.glyph_deltas, assets);
        let prev_extra = std::mem::replace(&mut self.extra_pinned_refs, delta.extra_pinned_refs);
        if let Some(next_overlays) = delta.overlays {
            *overlays = next_overlays;
        }
        assets.reconcile_resident_resources_delta(
            &delta.added_refs,
            &delta.removed_refs,
            &prev_extra,
            &self.extra_pinned_refs,
            &delta.added_glyphs,
            &delta.removed_glyphs,
            &delta.touched_images,
        )
    }

    /// Gather only the `(z_order, id)` candidates covering tile `(tx, ty)` for a local delta
    /// via a linear 4-way merge of already-sorted `BTreeSet<(i32, u64)>` streams (no sorting).
    pub(crate) fn gather_tile_nodes<'a>(
        &'a self,
        nodes: &'a BTreeMap<u64, DrawNode>,
        delta: &'a StagedLocalDelta,
        tx: u32,
        ty: u32,
    ) -> Vec<&'a DrawNode> {
        let keys = merge_sorted_keys(
            self.tile_nodes.get(&(tx, ty)),
            &self.global_nodes,
            delta.upsert_tile_nodes.get(&(tx, ty)),
            &delta.upsert_global_nodes,
            &delta.node_removals,
            &delta.node_upserts,
        );
        keys.into_iter()
            .filter_map(|(_, id)| delta.node_upserts.get(&id).or_else(|| nodes.get(&id)))
            .collect()
    }

    /// Gather the full sorted node list for a WebGL2 full redraw on top of a `LocalDelta`
    /// via a linear 2-way merge of `self.sorted_order` and sorted `delta.node_upserts` keys.
    #[cfg(any(test, all(feature = "gpu", target_arch = "wasm32")))]
    pub(crate) fn gather_all_sorted_nodes<'a>(
        &'a self,
        nodes: &'a BTreeMap<u64, DrawNode>,
        delta: &'a StagedLocalDelta,
    ) -> (Vec<&'a DrawNode>, u32) {
        let mut upsert_keys: Vec<(i32, u64)> = delta
            .node_upserts
            .iter()
            .map(|(&id, n)| (n.z_order, id))
            .collect();
        let sorted_inputs = if upsert_keys.len() > 1 {
            upsert_keys.sort_unstable();
            upsert_keys.len() as u32
        } else {
            0
        };
        let cap = self
            .sorted_order
            .len()
            .saturating_sub(delta.node_removals.len())
            .saturating_add(upsert_keys.len());
        let mut out = Vec::with_capacity(cap);
        let mut existing_iter = Some(self.sorted_order.iter());
        let mut next_existing =
            next_unmodified(&mut existing_iter, &delta.node_removals, &delta.node_upserts);
        let mut upsert_iter = upsert_keys.into_iter();
        let mut next_upsert = upsert_iter.next();
        loop {
            let (is_existing, key) = match (next_existing, next_upsert) {
                (Some(ek), Some(uk)) if ek <= uk => (true, ek),
                (Some(_), Some(uk)) => (false, uk),
                (Some(ek), None) => (true, ek),
                (None, Some(uk)) => (false, uk),
                (None, None) => break,
            };
            if is_existing {
                if let Some(node) = nodes.get(&key.1) {
                    out.push(node);
                }
                next_existing =
                    next_unmodified(&mut existing_iter, &delta.node_removals, &delta.node_upserts);
            } else {
                if let Some(node) = delta.node_upserts.get(&key.1) {
                    out.push(node);
                }
                next_upsert = upsert_iter.next();
            }
        }
        (out, sorted_inputs)
    }
}

fn next_unmodified(
    iter: &mut Option<std::collections::btree_set::Iter<'_, (i32, u64)>>,
    removals: &BTreeSet<u64>,
    upserts: &BTreeMap<u64, DrawNode>,
) -> Option<(i32, u64)> {
    let it = iter.as_mut()?;
    it.by_ref()
        .find(|&&k| !removals.contains(&k.1) && !upserts.contains_key(&k.1))
        .copied()
}

fn next_raw(
    iter: &mut Option<std::collections::btree_set::Iter<'_, (i32, u64)>>,
) -> Option<(i32, u64)> {
    iter.as_mut()?.next().copied()
}

fn merge_sorted_keys<'a>(
    old_tile: Option<&'a BTreeSet<(i32, u64)>>,
    old_global: &'a BTreeSet<(i32, u64)>,
    new_tile: Option<&'a BTreeSet<(i32, u64)>>,
    new_global: &'a BTreeSet<(i32, u64)>,
    removals: &BTreeSet<u64>,
    upserts: &BTreeMap<u64, DrawNode>,
) -> Vec<(i32, u64)> {
    let mut iters = [
        old_tile.map(BTreeSet::iter),
        Some(old_global.iter()),
        new_tile.map(BTreeSet::iter),
        Some(new_global.iter()),
    ];
    let mut heads = [
        next_unmodified(&mut iters[0], removals, upserts),
        next_unmodified(&mut iters[1], removals, upserts),
        next_raw(&mut iters[2]),
        next_raw(&mut iters[3]),
    ];
    let cap = old_tile.map_or(0, BTreeSet::len)
        + old_global.len()
        + new_tile.map_or(0, BTreeSet::len)
        + new_global.len();
    let mut out = Vec::with_capacity(cap);
    loop {
        let mut best: Option<(usize, (i32, u64))> = None;
        for (i, &h) in heads.iter().enumerate() {
            if let Some(k) = h
                && best.is_none_or(|(_, bk)| k < bk)
            {
                best = Some((i, k));
            }
        }
        let Some((idx, key)) = best else { break };
        out.push(key);
        heads[idx] = if idx < 2 {
            next_unmodified(&mut iters[idx], removals, upserts)
        } else {
            next_raw(&mut iters[idx])
        };
    }
    out
}

pub(crate) struct RenderedCpuPixels {
    pub(crate) pixels: PendingCpuPixels,
    pub(crate) redrawn_pixels: u64,
    pub(crate) copied_bytes: u64,
    pub(crate) resident_nodes: usize,
    pub(crate) raster_visited_nodes: u32,
    pub(crate) peak_mask_bytes: u64,
    pub(crate) peak_staging_bytes: u64,
    pub(crate) peak_alloc_bytes: u64,
}

fn tile_bounds(tx: u32, ty: u32, canvas_w: u16, canvas_h: u16) -> (u16, u16, u16, u16) {
    let ox = (tx * u32::from(TILE_SIZE)) as u16;
    let oy = (ty * u32::from(TILE_SIZE)) as u16;
    let tw = u32::from(TILE_SIZE).min(u32::from(canvas_w - ox)) as u16;
    let th = u32::from(TILE_SIZE).min(u32::from(canvas_h - oy)) as u16;
    (ox, oy, tw, th)
}

#[allow(clippy::too_many_arguments)]
pub(crate) fn render_full_content_cpu(
    content: &StagedContent,
    dirty_tiles: &BTreeSet<(u32, u32)>,
    assets: &mut AssetStore,
    canvas_w: u16,
    canvas_h: u16,
    full_len: usize,
    clear_color: AlphaColor<vello_common::color::Srgb>,
    fault_region: Option<u64>,
    fail_on_commit: bool,
) -> Result<RenderedCpuPixels, RasterError> {
    let sorted_nodes: Vec<&DrawNode> = content
        .new_sorted_ids
        .iter()
        .filter_map(|id| content.nodes.get(id))
        .collect();
    let view = SceneView {
        spatials: &content.spatials,
        clips: &content.clips,
        styles: &content.styles,
        nodes: &sorted_nodes,
    };
    let mut staging_content = vec![0u8; full_len];
    let mut frame_metrics = RenderMetrics::default();
    let mut redrawn_pixels = 0u64;
    let mut copied_bytes = 0u64;
    let stride = usize::from(canvas_w) * 4;

    for &(tx, ty) in dirty_tiles {
        let (ox, oy, tw, th) = tile_bounds(tx, ty, canvas_w, canvas_h);
        let (tile_rgba, tm) =
            render_region_cpu(&view, assets, ox, oy, tw, th, clear_color, fault_region)?;
        frame_metrics.merge_from(&tm);
        redrawn_pixels += u64::from(tw) * u64::from(th);

        let tile_stride = usize::from(tw) * 4;
        for row in 0..usize::from(th) {
            let dst_off = (usize::from(oy) + row) * stride + usize::from(ox) * 4;
            let src_off = row * tile_stride;
            staging_content[dst_off..dst_off + tile_stride]
                .copy_from_slice(&tile_rgba[src_off..src_off + tile_stride]);
        }
        copied_bytes = copied_bytes.saturating_add(tile_rgba.len() as u64);
    }

    if fail_on_commit {
        return Err(RasterError::InjectedFault("atomic commit fault".into()));
    }

    let mut staging_presented = staging_content.clone();
    copied_bytes = copied_bytes.saturating_add(full_len as u64);
    crate::player::composite_overlays(&mut staging_presented, canvas_w, canvas_h, &content.overlays);
    Ok(RenderedCpuPixels {
        pixels: PendingCpuPixels::Full {
            content: staging_content,
            presented: staging_presented,
        },
        redrawn_pixels,
        copied_bytes,
        resident_nodes: content.nodes.len(),
        raster_visited_nodes: frame_metrics.visited_nodes,
        peak_mask_bytes: frame_metrics.peak_mask_bytes,
        peak_staging_bytes: frame_metrics.peak_staging_bytes,
        peak_alloc_bytes: frame_metrics.peak_alloc_bytes,
    })
}

#[allow(clippy::too_many_arguments)]
pub(crate) fn render_partial_tiles_cpu(
    index: &SceneIndex,
    spatials: &BTreeMap<u32, Mat2D>,
    clips: &BTreeMap<u32, ClipSpec>,
    styles: &BTreeMap<u32, StyleSpec>,
    nodes: &BTreeMap<u64, DrawNode>,
    prev_overlays: &[OverlayItem],
    presented_content_rgba: &[u8],
    local_delta: Option<&StagedLocalDelta>,
    full_content: Option<&StagedContent>,
    dirty_tiles: &BTreeSet<(u32, u32)>,
    assets: &mut AssetStore,
    canvas_w: u16,
    canvas_h: u16,
    clear_color: AlphaColor<vello_common::color::Srgb>,
    fault_region: Option<u64>,
    fail_on_commit: bool,
) -> Result<RenderedCpuPixels, RasterError> {
    let mut content_tiles: Vec<OverlayPatch> = Vec::with_capacity(dirty_tiles.len());
    let mut frame_metrics = RenderMetrics::default();
    let mut redrawn_pixels = 0u64;
    let mut content_bytes = 0u64;
    let mut peak_staging_bytes = 0u64;
    let mut peak_alloc_bytes = 0u64;

    let (resident_nodes, next_overlays): (usize, &[OverlayItem]) = if let Some(delta) = local_delta
    {
        for &(tx, ty) in dirty_tiles {
            let (ox, oy, tw, th) = tile_bounds(tx, ty, canvas_w, canvas_h);
            let tile_nodes = index.gather_tile_nodes(nodes, delta, tx, ty);
            let view = SceneView {
                spatials,
                clips,
                styles,
                nodes: &tile_nodes,
            };
            let (tile_rgba, tm) =
                render_region_cpu(&view, assets, ox, oy, tw, th, clear_color, fault_region)?;
            peak_staging_bytes =
                peak_staging_bytes.max(content_bytes.saturating_add(tm.peak_staging_bytes));
            peak_alloc_bytes =
                peak_alloc_bytes.max(content_bytes.saturating_add(tm.peak_alloc_bytes));
            frame_metrics.merge_from(&tm);
            redrawn_pixels += u64::from(tw) * u64::from(th);
            content_bytes = content_bytes.saturating_add(tile_rgba.len() as u64);
            content_tiles.push((ox, oy, tw, th, tile_rgba));
        }
        (
            delta.next_resident_nodes,
            delta.overlays.as_deref().unwrap_or(prev_overlays),
        )
    } else {
        let content = full_content.expect("partial tiles requires LocalDelta or Content");
        let sorted_nodes: Vec<&DrawNode> = content
            .new_sorted_ids
            .iter()
            .filter_map(|id| content.nodes.get(id))
            .collect();
        let view = SceneView {
            spatials: &content.spatials,
            clips: &content.clips,
            styles: &content.styles,
            nodes: &sorted_nodes,
        };
        for &(tx, ty) in dirty_tiles {
            let (ox, oy, tw, th) = tile_bounds(tx, ty, canvas_w, canvas_h);
            let (tile_rgba, tm) =
                render_region_cpu(&view, assets, ox, oy, tw, th, clear_color, fault_region)?;
            peak_staging_bytes =
                peak_staging_bytes.max(content_bytes.saturating_add(tm.peak_staging_bytes));
            peak_alloc_bytes =
                peak_alloc_bytes.max(content_bytes.saturating_add(tm.peak_alloc_bytes));
            frame_metrics.merge_from(&tm);
            redrawn_pixels += u64::from(tw) * u64::from(th);
            content_bytes = content_bytes.saturating_add(tile_rgba.len() as u64);
            content_tiles.push((ox, oy, tw, th, tile_rgba));
        }
        (content.nodes.len(), content.overlays.as_slice())
    };

    if fail_on_commit {
        return Err(RasterError::InjectedFault("atomic commit fault".into()));
    }

    let (presented_patches, patch_stage_copied, presented_patch_bytes) =
        stage_partial_presented_patches(
            presented_content_rgba,
            canvas_w,
            canvas_h,
            prev_overlays,
            next_overlays,
            &content_tiles,
        );
    let combined_stage = content_bytes.saturating_add(presented_patch_bytes);
    peak_staging_bytes = peak_staging_bytes.max(combined_stage);
    peak_alloc_bytes = peak_alloc_bytes.max(combined_stage);
    let commit_copied = content_bytes.saturating_add(if presented_patches.is_some() {
        presented_patch_bytes
    } else {
        content_bytes
    });
    Ok(RenderedCpuPixels {
        pixels: PendingCpuPixels::PartialTiles {
            content_tiles,
            presented_patches,
        },
        redrawn_pixels,
        copied_bytes: patch_stage_copied.saturating_add(commit_copied),
        resident_nodes,
        raster_visited_nodes: frame_metrics.visited_nodes,
        peak_mask_bytes: frame_metrics.peak_mask_bytes,
        peak_staging_bytes,
        peak_alloc_bytes,
    })
}

#[cfg(test)]
#[path = "player_index_tests.rs"]
mod tests;
