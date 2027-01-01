//! G06 atomic retained WOSC v2 player with exact transform-aware dirty tiles,
//! two-phase host-confirmed presentation, dirty-rect overlay patching, and LRU asset budget.

use std::collections::{BTreeMap, BTreeSet};

use vello_common::color::AlphaColor;

use crate::asset_store::{AssetBudget, AssetStats, AssetStore, RenderMetrics, SceneView};
use crate::cpu_renderer::render_region_cpu;
use crate::error::RasterError;
use crate::player_dirty::{
    ShadowScene, apply_overlay_patches, apply_scene_delta_ops, compute_effective_states,
    compute_overlay_dirty_rects, node_effective_dirty_rect_with_style, stage_overlay_patches,
    validate_overlay_items,
};
pub use crate::player_dirty::{
    ApplyOutcome, FaultHook, OverlayPatch, PlayerStats, StageRenderOutcome,
};
pub(crate) use crate::player_dirty::{
    CommitStats, PendingCpuFrame, PendingCpuPixels, StagedContent, StagedFrame, StagedTables,
};
use crate::player_index::{
    SceneIndex, can_use_local_delta, mark_rect_tiles, prepare_local_delta,
    render_full_content_cpu, render_partial_tiles_cpu,
};
use crate::wosc::*;
use crate::wosc_decode::decode_wosc_frame;

pub const TILE_SIZE: u16 = 256;

/// Cloned tables for full cold GPU redraws without conflicting with `&mut assets`.
#[cfg(all(feature = "gpu", feature = "wasm", target_arch = "wasm32"))]
pub(crate) struct OwnedSceneSnapshot {
    pub(crate) spatials: BTreeMap<u32, Mat2D>,
    pub(crate) clips: BTreeMap<u32, ClipSpec>,
    pub(crate) styles: BTreeMap<u32, StyleSpec>,
    pub(crate) nodes: Vec<DrawNode>,
    pub(crate) overlays: Vec<OverlayItem>,
}

/// Atomic retained player presenting straight RGBA8 frames backed by Vello CPU.
pub struct WindowedPlayer {
    width: u16,
    height: u16,
    clear_color: AlphaColor<vello_common::color::Srgb>,
    viewport: Option<ViewportSpec>,
    spatials: BTreeMap<u32, Mat2D>,
    clips: BTreeMap<u32, ClipSpec>,
    styles: BTreeMap<u32, StyleSpec>,
    nodes: BTreeMap<u64, DrawNode>,
    overlays: Vec<OverlayItem>,
    index: SceneIndex,
    presented_content_rgba: Vec<u8>,
    presented_rgba: Vec<u8>,
    pending: Option<PendingCpuFrame>,
    has_frame: bool,
    presented_generation: u64,
    presented_doc_version: u64,
    pub assets: AssetStore,
    pub fault_hook: FaultHook,
    stats: PlayerStats,
}

impl WindowedPlayer {
    pub fn new(width: u16, height: u16) -> Self {
        let len = usize::from(width) * usize::from(height) * 4;
        let white = vec![255u8; len];
        Self {
            width,
            height,
            clear_color: AlphaColor::WHITE,
            viewport: None,
            spatials: BTreeMap::new(),
            clips: BTreeMap::new(),
            styles: BTreeMap::new(),
            nodes: BTreeMap::new(),
            overlays: Vec::new(),
            index: SceneIndex::default(),
            presented_content_rgba: white.clone(),
            presented_rgba: white,
            pending: None,
            has_frame: false,
            presented_generation: 0,
            presented_doc_version: 0,
            assets: AssetStore::new(),
            fault_hook: FaultHook::None,
            stats: PlayerStats::default(),
        }
    }

    pub fn with_clear_color(mut self, color: Rgba8) -> Self {
        self.clear_color = AlphaColor::from_rgba8(color.r, color.g, color.b, color.a);
        let len = usize::from(self.width) * usize::from(self.height) * 4;
        let mut buf = Vec::with_capacity(len);
        for _ in 0..usize::from(self.width) * usize::from(self.height) {
            buf.extend_from_slice(&color.to_array());
        }
        self.presented_content_rgba = buf.clone();
        self.presented_rgba = buf;
        self
    }

    pub fn width(&self) -> u16 {
        self.width
    }

    pub fn height(&self) -> u16 {
        self.height
    }

    pub fn has_frame(&self) -> bool {
        self.has_frame
    }

    pub fn has_pending(&self) -> bool {
        self.pending.is_some()
    }

    pub fn presented_generation(&self) -> u64 {
        self.presented_generation
    }

    pub fn presented_doc_version(&self) -> u64 {
        self.presented_doc_version
    }

    pub fn resident_nodes(&self) -> usize {
        self.nodes.len()
    }

    pub fn presented_rgba(&self) -> &[u8] {
        &self.presented_rgba
    }

    pub fn presented_content_rgba(&self) -> &[u8] {
        &self.presented_content_rgba
    }

    pub fn pending_is_noop(&self) -> bool {
        matches!(
            self.pending.as_ref().map(|p| &p.pixels),
            Some(PendingCpuPixels::NoOp)
        )
    }

    pub fn pending_rgba(&self) -> Option<&[u8]> {
        match self.pending.as_ref()?.pixels {
            PendingCpuPixels::Full { ref presented, .. } => Some(presented.as_slice()),
            PendingCpuPixels::NoOp
            | PendingCpuPixels::PartialTiles { .. }
            | PendingCpuPixels::OverlayPatches(_) => None,
        }
    }

    pub fn pending_overlay_patches(&self) -> Option<&[OverlayPatch]> {
        match self.pending.as_ref()?.pixels {
            PendingCpuPixels::OverlayPatches(ref patches) => Some(patches.as_slice()),
            PendingCpuPixels::PartialTiles {
                ref content_tiles,
                ref presented_patches,
            } => Some(
                presented_patches
                    .as_deref()
                    .unwrap_or(content_tiles.as_slice()),
            ),
            PendingCpuPixels::NoOp | PendingCpuPixels::Full { .. } => None,
        }
    }

    pub fn set_asset_budget(&mut self, budget: AssetBudget) {
        let _ = self.set_asset_budget_with_evictions(budget);
    }

    pub(crate) fn set_asset_budget_with_evictions(
        &mut self,
        budget: AssetBudget,
    ) -> Vec<(u64, u64)> {
        self.assets.set_budget(budget);
        self.assets.reconcile_to_pinned()
    }

    pub fn asset_budget(&self) -> AssetBudget {
        self.assets.budget()
    }

    pub fn asset_stats(&self) -> AssetStats {
        self.assets.stats()
    }

    pub fn stats(&self) -> PlayerStats {
        let mut s = self.stats.clone();
        s.glyph_cache = self.assets.glyphs.stats();
        s.assets = self.assets.stats();
        s
    }

    #[cfg(all(feature = "gpu", feature = "wasm", target_arch = "wasm32"))]
    pub(crate) fn clear_color(&self) -> AlphaColor<vello_common::color::Srgb> {
        self.clear_color
    }

    #[cfg(all(feature = "gpu", target_arch = "wasm32"))]
    #[allow(clippy::type_complexity)]
    pub(crate) fn split_for_gpu_local_delta(
        &mut self,
    ) -> (
        &SceneIndex,
        &BTreeMap<u32, Mat2D>,
        &BTreeMap<u32, ClipSpec>,
        &BTreeMap<u32, StyleSpec>,
        &BTreeMap<u64, DrawNode>,
        &[OverlayItem],
        &mut AssetStore,
    ) {
        (
            &self.index,
            &self.spatials,
            &self.clips,
            &self.styles,
            &self.nodes,
            &self.overlays,
            &mut self.assets,
        )
    }

    #[cfg(all(feature = "gpu", feature = "wasm", target_arch = "wasm32"))]
    pub(crate) fn snapshot_for_cold_redraw(&self) -> OwnedSceneSnapshot {
        let mut nodes: Vec<DrawNode> = self.nodes.values().cloned().collect();
        nodes.sort_by_key(|n| (n.z_order, n.id));
        OwnedSceneSnapshot {
            spatials: self.spatials.clone(),
            clips: self.clips.clone(),
            styles: self.styles.clone(),
            nodes,
            overlays: self.overlays.clone(),
        }
    }

    fn total_tile_grid(&self) -> (u32, u32) {
        let tx = u32::from(self.width).div_ceil(u32::from(TILE_SIZE));
        let ty = u32::from(self.height).div_ceil(u32::from(TILE_SIZE));
        (tx, ty)
    }

    /// Decode, validate, stage, rasterize, and atomically commit a WOSC v2 frame.
    pub fn apply_wosc_bytes(&mut self, bytes: &[u8]) -> Result<ApplyOutcome, RasterError> {
        let frame = decode_wosc_frame(bytes)?;
        self.apply_frame(&frame)
    }

    /// Validate and stage a decoded `SceneFrame` without mutating retained state.
    pub(crate) fn stage_frame(&self, frame: &SceneFrame) -> Result<StagedFrame, ApplyOutcome> {
        let (is_reset, target_gen, doc_ver) = match frame {
            SceneFrame::Reset {
                generation,
                doc_version,
                ..
            } => {
                if *generation == 0 {
                    return Err(ApplyOutcome::Rejected {
                        reason: "reset_zero_generation".into(),
                    });
                }
                if self.has_frame && *generation <= self.presented_generation {
                    return Err(ApplyOutcome::NeedResync {
                        expected_base: self.presented_generation,
                        got_base: 0,
                    });
                }
                (true, *generation, *doc_version)
            }
            SceneFrame::Delta {
                base_generation,
                target_generation,
                doc_version,
                ..
            } => {
                if !self.has_frame {
                    return Err(ApplyOutcome::NeedResync {
                        expected_base: 0,
                        got_base: *base_generation,
                    });
                }
                if *target_generation <= self.presented_generation {
                    return Err(ApplyOutcome::NeedResync {
                        expected_base: self.presented_generation,
                        got_base: *base_generation,
                    });
                }
                if *base_generation != self.presented_generation {
                    return Err(ApplyOutcome::NeedResync {
                        expected_base: self.presented_generation,
                        got_base: *base_generation,
                    });
                }
                (false, *target_generation, *doc_version)
            }
        };

        let (grid_w, grid_h) = self.total_tile_grid();
        let total_tiles = grid_w * grid_h;

        // Empty Delta fast path: zero clones, scans, sorts, or pixel work; preserves overlays.
        if !is_reset && frame.required_resources().is_empty() && frame.ops().is_empty() {
            return Ok(StagedFrame {
                target_gen,
                doc_ver,
                tables: StagedTables::NoOp,
                dirty_tiles: BTreeSet::new(),
                total_tiles,
                full_dirty: false,
                prepare_visited_nodes: 0,
                dirty_sorted_nodes: 0,
            });
        }

        // Pure overlay-only Delta fast path: zero BTreeMap clones, zero node scans, zero sorts.
        if !is_reset
            && frame.required_resources().is_empty()
            && !frame.ops().is_empty()
            && frame
                .ops()
                .iter()
                .all(|op| matches!(op, SceneDeltaOp::UpdateOverlay(_)))
        {
            let mut next_overlays: &[OverlayItem] = &[];
            for op in frame.ops() {
                if let SceneDeltaOp::UpdateOverlay(items) = op {
                    validate_overlay_items(items)?;
                    next_overlays = items.as_slice();
                }
            }
            return Ok(StagedFrame {
                target_gen,
                doc_ver,
                tables: StagedTables::OverlayOnly(next_overlays.to_vec()),
                dirty_tiles: BTreeSet::new(),
                total_tiles,
                full_dirty: false,
                prepare_visited_nodes: 0,
                dirty_sorted_nodes: 0,
            });
        }

        // Local-delta fast path: zero full-scene clones, sorts, or scans when no state ops exist.
        if can_use_local_delta(self.index.state_op_count, is_reset, frame.ops()) {
            let local = prepare_local_delta(
                &self.nodes,
                &self.spatials,
                &self.clips,
                &self.styles,
                &self.index,
                &self.assets,
                self.width,
                self.height,
                frame,
            )?;
            return Ok(StagedFrame {
                target_gen,
                doc_ver,
                tables: StagedTables::LocalDelta(Box::new(local.delta)),
                dirty_tiles: local.dirty_tiles,
                total_tiles,
                full_dirty: false,
                prepare_visited_nodes: local.prepare_visited_nodes,
                dirty_sorted_nodes: local.dirty_sorted_nodes,
            });
        }

        // 1. Validate required resources up front with zero mutation.
        let mut missing = Vec::new();
        for &r in frame.required_resources() {
            if !self.assets.has_resource(r) && !missing.contains(&r) {
                missing.push(r);
            }
        }

        // 2. Stage shadow scene state and apply delta ops.
        let mut shadow = ShadowScene {
            viewport: if is_reset { None } else { self.viewport },
            spatials: if is_reset {
                BTreeMap::new()
            } else {
                self.spatials.clone()
            },
            clips: if is_reset {
                BTreeMap::new()
            } else {
                self.clips.clone()
            },
            styles: if is_reset {
                BTreeMap::new()
            } else {
                self.styles.clone()
            },
            nodes: if is_reset {
                BTreeMap::new()
            } else {
                self.nodes.clone()
            },
            overlays: if is_reset {
                Vec::new()
            } else {
                self.overlays.clone()
            },
        };
        let mut dirty_tiles = BTreeSet::new();
        let flags = apply_scene_delta_ops(
            &mut shadow,
            frame.ops(),
            is_reset,
            !frame.required_resources().is_empty(),
        )?;
        let changed_ids = flags.changed_ids;
        let z_order_changed = flags.z_order_changed;
        let mut full_dirty = flags.full_dirty;
        let content_touched = flags.content_touched;
        let ShadowScene {
            viewport: s_vp,
            spatials: s_spatials,
            clips: s_clips,
            styles: s_styles,
            nodes: s_nodes,
            overlays: s_overlays,
        } = shadow;

        // 3. Validate dangling references, referenced resources, and active budgets.
        let mut active_refs: BTreeSet<ResourceRef> =
            frame.required_resources().iter().copied().collect();
        let mut active_glyphs: BTreeSet<(u64, u64, u32)> = BTreeSet::new();
        for node in s_nodes.values() {
            if node.spatial_id != 0 && !s_spatials.contains_key(&node.spatial_id) {
                return Err(ApplyOutcome::Rejected {
                    reason: format!(
                        "node {} dangling spatial_id={}",
                        node.id, node.spatial_id
                    ),
                });
            }
            if node.clip_id != 0 && !s_clips.contains_key(&node.clip_id) {
                return Err(ApplyOutcome::Rejected {
                    reason: format!("node {} dangling clip_id={}", node.id, node.clip_id),
                });
            }
            if node.style_id != 0 && !s_styles.contains_key(&node.style_id) {
                return Err(ApplyOutcome::Rejected {
                    reason: format!("node {} dangling style_id={}", node.id, node.style_id),
                });
            }
            for &r in &node.resource_refs {
                active_refs.insert(r);
                if !self.assets.has_resource(r) && !missing.contains(&r) {
                    missing.push(r);
                }
            }
            AssetStore::collect_op_resource_refs(&node.op, &mut active_refs);
            AssetStore::collect_op_active_glyphs(&node.op, &mut active_glyphs);
            self.assets.collect_missing_for_op(&node.op, &mut missing);
        }
        let budget = self.assets.budget();
        let active_img_bytes = self.assets.active_image_bytes(&active_refs);
        if active_img_bytes > budget.max_image_bytes {
            return Err(ApplyOutcome::Rejected {
                reason: format!(
                    "active_image_budget_exceeded: active={active_img_bytes} > budget={}",
                    budget.max_image_bytes
                ),
            });
        }
        let unique_active_glyphs = active_glyphs.len();
        if unique_active_glyphs > budget.max_glyph_entries {
            return Err(ApplyOutcome::Rejected {
                reason: format!(
                    "active_glyph_budget_exceeded: active={unique_active_glyphs} > budget={}",
                    budget.max_glyph_entries
                ),
            });
        }
        if !missing.is_empty() {
            return Err(ApplyOutcome::WaitingForResource { missing });
        }

        // 4. Sort once for dirty-tile computation and reuse `new_sorted_ids` during rasterization.
        let prepare_visited_nodes = s_nodes.len() as u32;
        let (new_sorted_ids, dirty_sorted_nodes) = if content_touched && !full_dirty {
            let mut old_sorted: Vec<&DrawNode> = self.nodes.values().collect();
            old_sorted.sort_by_key(|n| (n.z_order, n.id));
            let mut new_sorted: Vec<&DrawNode> = s_nodes.values().collect();
            new_sorted.sort_by_key(|n| (n.z_order, n.id));
            let sorted_count = (old_sorted.len() + new_sorted.len()) as u32;

            if z_order_changed
                && (old_sorted.iter().any(|n| n.op.is_state_op())
                    || new_sorted.iter().any(|n| n.op.is_state_op()))
            {
                full_dirty = true;
            } else {
                let old_effective =
                    compute_effective_states(&old_sorted, &self.spatials, &self.styles);
                let new_effective = compute_effective_states(&new_sorted, &s_spatials, &s_styles);
                for id in &changed_ids {
                    if let Some(old) = self.nodes.get(id) {
                        let (mat, st) = old_effective.get(id).copied().unwrap_or_default();
                        mark_rect_tiles(node_effective_dirty_rect_with_style(old, mat, &st), self.width, self.height, &mut dirty_tiles);
                    }
                    if let Some(new) = s_nodes.get(id) {
                        let (mat, st) = new_effective.get(id).copied().unwrap_or_default();
                        mark_rect_tiles(node_effective_dirty_rect_with_style(new, mat, &st), self.width, self.height, &mut dirty_tiles);
                    }
                }
                for (id, new_node) in &s_nodes {
                    if changed_ids.contains(id) {
                        continue;
                    }
                    let (om, os) = old_effective.get(id).copied().unwrap_or_default();
                    let (nm, ns) = new_effective.get(id).copied().unwrap_or_default();
                    if om != nm || os != ns {
                        if let Some(old_node) = self.nodes.get(id) {
                            mark_rect_tiles(node_effective_dirty_rect_with_style(old_node, om, &os), self.width, self.height, &mut dirty_tiles);
                        }
                        mark_rect_tiles(node_effective_dirty_rect_with_style(new_node, nm, &ns), self.width, self.height, &mut dirty_tiles);
                    }
                }
            }
            (
                new_sorted.iter().map(|n| n.id).collect::<Vec<u64>>(),
                sorted_count,
            )
        } else {
            let mut new_sorted: Vec<&DrawNode> = s_nodes.values().collect();
            new_sorted.sort_by_key(|n| (n.z_order, n.id));
            let sorted_count = new_sorted.len() as u32;
            (
                new_sorted.iter().map(|n| n.id).collect::<Vec<u64>>(),
                sorted_count,
            )
        };

        Ok(StagedFrame {
            target_gen,
            doc_ver,
            tables: StagedTables::Content(Box::new(StagedContent {
                viewport: s_vp,
                spatials: s_spatials,
                clips: s_clips,
                styles: s_styles,
                nodes: s_nodes,
                overlays: s_overlays,
                new_sorted_ids,
                active_refs,
                active_glyphs,
                frame_required_resources: frame.required_resources().to_vec(),
            })),
            dirty_tiles,
            total_tiles,
            full_dirty,
            prepare_visited_nodes,
            dirty_sorted_nodes,
        })
    }

    pub(crate) fn commit_staged_metadata(
        &mut self,
        staged: StagedFrame,
        commit: CommitStats,
    ) -> (ApplyOutcome, Vec<(u64, u64)>) {
        let total_tiles = staged.total_tiles;
        let target_gen = staged.target_gen;
        let doc_ver = staged.doc_ver;
        let evicted_images = match staged.tables {
            StagedTables::NoOp => {
                self.assets.clear_staged_pins();
                Vec::new()
            }
            StagedTables::OverlayOnly(overlays) => {
                self.overlays = overlays;
                self.assets.clear_staged_pins();
                Vec::new()
            }
            StagedTables::LocalDelta(delta) => self.index.commit_local_delta(
                *delta,
                &mut self.nodes,
                &mut self.overlays,
                &mut self.assets,
            ),
            StagedTables::Content(content) => {
                let StagedContent {
                    viewport,
                    spatials,
                    clips,
                    styles,
                    nodes,
                    overlays,
                    new_sorted_ids,
                    active_refs,
                    active_glyphs,
                    frame_required_resources,
                } = *content;
                self.viewport = viewport;
                self.spatials = spatials;
                self.clips = clips;
                self.styles = styles;
                self.nodes = nodes;
                self.overlays = overlays;
                self.index.rebuild(
                    &new_sorted_ids,
                    &self.nodes,
                    &self.spatials,
                    &self.styles,
                    &self.assets,
                    self.width,
                    self.height,
                    &frame_required_resources,
                );
                self.assets
                    .reconcile_resident_resources(&active_refs, &active_glyphs)
            }
        };
        self.has_frame = true;
        self.presented_generation = target_gen;
        self.presented_doc_version = doc_ver;

        self.stats.peak_mask_bytes = self.stats.peak_mask_bytes.max(commit.peak_mask_bytes);
        self.stats.peak_staging_bytes = self.stats.peak_staging_bytes.max(commit.peak_staging_bytes);
        self.stats.peak_alloc_bytes = self.stats.peak_alloc_bytes.max(commit.peak_alloc_bytes);
        self.stats.last_redrawn_pixels = commit.redrawn_pixels;
        self.stats.last_gpu_redrawn_pixels = commit.gpu_redrawn_pixels;
        self.stats.last_copied_bytes = commit.copied_bytes;
        self.stats.last_visited_nodes = commit.visited_nodes;
        self.stats.last_sorted_nodes = commit.sorted_nodes;
        self.stats.last_prepare_visited_nodes = commit.prepare_visited_nodes;
        self.stats.last_dirty_sorted_nodes = commit.dirty_sorted_nodes;
        self.stats.last_raster_visited_nodes = commit.raster_visited_nodes;
        self.stats.last_dirty_tiles = commit.dirty_tiles;
        self.stats.last_total_tiles = total_tiles;
        self.stats.last_overlay_only = commit.overlay_only;

        let outcome = ApplyOutcome::Applied {
            generation: target_gen,
            doc_version: doc_ver,
            resident_nodes: self.nodes.len(),
            dirty_tiles: commit.dirty_tiles,
            total_tiles,
            redrawn_pixels: commit.redrawn_pixels,
            gpu_redrawn_pixels: commit.gpu_redrawn_pixels,
            copied_bytes: commit.copied_bytes,
            visited_nodes: commit.visited_nodes,
            sorted_nodes: commit.sorted_nodes,
            prepare_visited_nodes: commit.prepare_visited_nodes,
            dirty_sorted_nodes: commit.dirty_sorted_nodes,
            raster_visited_nodes: commit.raster_visited_nodes,
            overlay_only: commit.overlay_only,
            peak_mask_bytes: commit.peak_mask_bytes,
            peak_staging_bytes: commit.peak_staging_bytes,
            peak_alloc_bytes: commit.peak_alloc_bytes,
        };
        (outcome, evicted_images)
    }

    /// Decode, validate, and render a WOSC v2 frame into `self.pending` without advancing
    /// `presented_generation` or mutating `presented_rgba`.
    pub fn stage_and_render_wosc_bytes(
        &mut self,
        bytes: &[u8],
    ) -> Result<StageRenderOutcome, RasterError> {
        self.pending = None;
        self.assets.clear_staged_pins();
        let frame = match decode_wosc_frame(bytes) {
            Ok(f) => f,
            Err(err) => {
                self.assets.reconcile_to_pinned();
                return Err(err);
            }
        };
        self.stage_and_render_frame(&frame)
    }

    /// Validate and render a decoded `SceneFrame` into `self.pending` without committing it.
    pub fn stage_and_render_frame(
        &mut self,
        frame: &SceneFrame,
    ) -> Result<StageRenderOutcome, RasterError> {
        self.pending = None;
        self.assets.clear_staged_pins();
        let res = self.stage_and_render_frame_inner(frame);
        if matches!(&res, Ok(StageRenderOutcome::Rejected { .. }) | Err(_)) {
            self.assets.clear_staged_pins();
            self.assets.reconcile_to_pinned();
        }
        res
    }

    fn stage_and_render_frame_inner(
        &mut self,
        frame: &SceneFrame,
    ) -> Result<StageRenderOutcome, RasterError> {
        let mut staged = match self.stage_frame(frame) {
            Ok(s) => s,
            Err(outcome) => {
                return Ok(match outcome {
                    ApplyOutcome::NeedResync {
                        expected_base,
                        got_base,
                    } => StageRenderOutcome::NeedResync {
                        expected_base,
                        got_base,
                    },
                    ApplyOutcome::WaitingForResource { missing } => {
                        StageRenderOutcome::WaitingForResource { missing }
                    }
                    ApplyOutcome::Rejected { reason } => StageRenderOutcome::Rejected { reason },
                    ApplyOutcome::Applied { .. } => unreachable!(),
                });
            }
        };

        // Empty Delta and overlay-only fast paths: zero full-frame or table clone.
        let (pixels, commit) = match staged.tables {
            StagedTables::NoOp => {
                if matches!(self.fault_hook, FaultHook::FailOnAlloc) {
                    return Err(RasterError::InjectedFault("allocation fault on empty delta".into()));
                }
                if matches!(self.fault_hook, FaultHook::FailOnCommit) {
                    return Err(RasterError::InjectedFault("commit fault on empty delta".into()));
                }
                (Some(PendingCpuPixels::NoOp), CommitStats::zero(false))
            }
            StagedTables::OverlayOnly(ref next_overlays) => {
                if matches!(self.fault_hook, FaultHook::FailOnAlloc) {
                    return Err(RasterError::InjectedFault("allocation fault on overlay".into()));
                }
                let rects = compute_overlay_dirty_rects(
                    &self.overlays,
                    next_overlays,
                    self.width,
                    self.height,
                );
                let (patches, stage_copied) = stage_overlay_patches(
                    &self.presented_content_rgba,
                    self.width,
                    &rects,
                    next_overlays,
                );
                if matches!(self.fault_hook, FaultHook::FailOnCommit) {
                    return Err(RasterError::InjectedFault("commit fault on overlay".into()));
                }
                let mut c = CommitStats::zero(true);
                c.copied_bytes = stage_copied.saturating_mul(2);
                c.peak_staging_bytes = stage_copied;
                c.peak_alloc_bytes = stage_copied;
                (Some(PendingCpuPixels::OverlayPatches(patches)), c)
            }
            _ => (None, CommitStats::zero(false)),
        };
        if let Some(pixels) = pixels {
            let ready = commit.to_ready(staged.target_gen, staged.doc_ver, self.nodes.len(), staged.total_tiles);
            self.pending = Some(PendingCpuFrame { staged, pixels, commit });
            return Ok(ready);
        }

        let (grid_w, grid_h) = self.total_tile_grid();
        if staged.full_dirty {
            for ty in 0..grid_h {
                for tx in 0..grid_w {
                    staged.dirty_tiles.insert((tx, ty));
                }
            }
        }

        // Fault check before allocating staging buffer.
        if matches!(self.fault_hook, FaultHook::FailOnAlloc) {
            return Err(RasterError::InjectedFault("staging allocation fault".into()));
        }

        let fault_region = match self.fault_hook {
            FaultHook::FailOnRegionDraw(r) => Some(r),
            _ => None,
        };
        let fail_on_commit = matches!(self.fault_hook, FaultHook::FailOnCommit);
        let rendered = if staged.full_dirty {
            let StagedTables::Content(ref content) = staged.tables else {
                unreachable!("full_dirty always uses StagedTables::Content")
            };
            render_full_content_cpu(
                content,
                &staged.dirty_tiles,
                &mut self.assets,
                self.width,
                self.height,
                self.presented_content_rgba.len(),
                self.clear_color,
                fault_region,
                fail_on_commit,
            )?
        } else {
            let (local_delta, full_content) = match staged.tables {
                StagedTables::LocalDelta(ref d) => (Some(d.as_ref()), None),
                StagedTables::Content(ref c) => (None, Some(c.as_ref())),
                StagedTables::NoOp | StagedTables::OverlayOnly(_) => unreachable!(),
            };
            render_partial_tiles_cpu(
                &self.index,
                &self.spatials,
                &self.clips,
                &self.styles,
                &self.nodes,
                &self.overlays,
                &self.presented_content_rgba,
                local_delta,
                full_content,
                &staged.dirty_tiles,
                &mut self.assets,
                self.width,
                self.height,
                self.clear_color,
                fault_region,
                fail_on_commit,
            )?
        };

        let dirty_count = staged.dirty_tiles.len() as u32;
        let prepare_visited_nodes = staged.prepare_visited_nodes;
        let dirty_sorted_nodes = staged.dirty_sorted_nodes;
        // CPU LocalDelta uses pre-bucketed BTreeSets and a 4-way linear merge (zero sort_unstable).
        let sorted_nodes = match staged.tables {
            StagedTables::LocalDelta(_) | StagedTables::NoOp | StagedTables::OverlayOnly(_) => 0,
            StagedTables::Content(_) => staged.dirty_sorted_nodes,
        };
        let raster_visited_nodes = rendered.raster_visited_nodes;
        let visited_nodes = prepare_visited_nodes.saturating_add(raster_visited_nodes);
        let commit = CommitStats {
            redrawn_pixels: rendered.redrawn_pixels,
            gpu_redrawn_pixels: 0,
            copied_bytes: rendered.copied_bytes,
            visited_nodes,
            sorted_nodes,
            prepare_visited_nodes,
            dirty_sorted_nodes,
            raster_visited_nodes,
            dirty_tiles: dirty_count,
            overlay_only: false,
            peak_mask_bytes: rendered.peak_mask_bytes,
            peak_staging_bytes: rendered.peak_staging_bytes,
            peak_alloc_bytes: rendered.peak_alloc_bytes,
        };
        let ready = commit.to_ready(staged.target_gen, staged.doc_ver, rendered.resident_nodes, staged.total_tiles);
        match staged.tables {
            StagedTables::Content(ref content) => {
                self.assets
                    .set_staged_pins(&content.active_refs, &content.active_glyphs);
            }
            StagedTables::LocalDelta(ref delta) => {
                self.assets.set_staged_pins_delta(
                    &delta.added_refs,
                    &delta.extra_pinned_refs,
                    &delta.added_glyphs,
                );
            }
            StagedTables::NoOp | StagedTables::OverlayOnly(_) => {}
        }
        self.pending = Some(PendingCpuFrame {
            staged,
            pixels: rendered.pixels,
            commit,
        });
        Ok(ready)
    }

    /// Atomically promote `self.pending` into presented state and reconcile the asset budget.
    pub fn commit_pending(&mut self) -> Result<ApplyOutcome, RasterError> {
        self.commit_pending_with_evictions().map(|(outcome, _)| outcome)
    }

    pub(crate) fn commit_pending_with_evictions(
        &mut self,
    ) -> Result<(ApplyOutcome, Vec<(u64, u64)>), RasterError> {
        let pending = self
            .pending
            .take()
            .ok_or_else(|| RasterError::StateError("no pending staged frame".into()))?;
        if matches!(self.fault_hook, FaultHook::FailOnCommit) {
            self.assets.clear_staged_pins();
            self.assets.reconcile_to_pinned();
            return Err(RasterError::InjectedFault("atomic commit fault".into()));
        }
        match pending.pixels {
            PendingCpuPixels::NoOp => {}
            PendingCpuPixels::Full { content, presented } => {
                self.presented_content_rgba = content;
                self.presented_rgba = presented;
            }
            PendingCpuPixels::PartialTiles {
                content_tiles,
                presented_patches,
            } => {
                let _ = apply_overlay_patches(
                    &mut self.presented_content_rgba,
                    self.width,
                    &content_tiles,
                );
                let target_patches = presented_patches.as_deref().unwrap_or(&content_tiles);
                let _ = apply_overlay_patches(&mut self.presented_rgba, self.width, target_patches);
            }
            PendingCpuPixels::OverlayPatches(patches) => {
                let _ = apply_overlay_patches(&mut self.presented_rgba, self.width, &patches);
            }
        }
        Ok(self.commit_staged_metadata(pending.staged, pending.commit))
    }

    /// Clear any staged candidate frame without evicting prefetched images.
    #[cfg(feature = "wasm")]
    pub(crate) fn clear_pending_without_reconcile(&mut self) {
        self.pending = None;
        self.assets.clear_staged_pins();
    }

    /// Drop any staged candidate frame and reconcile unpinned assets back to budget.
    pub fn discard_pending(&mut self) {
        let _ = self.discard_pending_with_evictions();
    }

    pub(crate) fn discard_pending_with_evictions(&mut self) -> Vec<(u64, u64)> {
        self.pending = None;
        self.assets.clear_staged_pins();
        self.assets.reconcile_to_pinned()
    }

    /// Validate, stage, rasterize, and atomically commit a decoded `SceneFrame`.
    pub fn apply_frame(&mut self, frame: &SceneFrame) -> Result<ApplyOutcome, RasterError> {
        match self.stage_and_render_frame(frame)? {
            StageRenderOutcome::Ready { .. } => self.commit_pending(),
            other => Ok(other.into_apply_outcome()),
        }
    }

    /// Cold untiled full redraw returning `(content_rgba, presented_rgba, metrics)`.
    pub fn render_full_cold_split(
        &mut self,
    ) -> Result<(Vec<u8>, Vec<u8>, RenderMetrics), RasterError> {
        let mut sorted_nodes: Vec<&DrawNode> = self.nodes.values().collect();
        sorted_nodes.sort_by_key(|n| (n.z_order, n.id));
        let view = SceneView {
            spatials: &self.spatials,
            clips: &self.clips,
            styles: &self.styles,
            nodes: &sorted_nodes,
        };
        let (content_rgba, metrics) = render_region_cpu(
            &view,
            &mut self.assets,
            0,
            0,
            self.width,
            self.height,
            self.clear_color,
            None,
        )?;
        let mut presented_rgba = content_rgba.clone();
        composite_overlays(&mut presented_rgba, self.width, self.height, &self.overlays);
        Ok((content_rgba, presented_rgba, metrics))
    }

    /// Install cold-rendered buffers after the host confirms presentation succeeded.
    pub fn install_cold_presented(&mut self, content_rgba: Vec<u8>, presented_rgba: Vec<u8>) {
        self.presented_content_rgba = content_rgba;
        self.presented_rgba = presented_rgba;
    }

    /// Cold untiled full redraw of the current resident scene for parity verification.
    pub fn render_full_cold(&mut self) -> Result<(Vec<u8>, RenderMetrics), RasterError> {
        let (_, presented_rgba, metrics) = self.render_full_cold_split()?;
        Ok((presented_rgba, metrics))
    }
}

/// Alpha-blend overlays directly on top of straight RGBA8 staging buffer.
pub fn composite_overlays(buf: &mut [u8], width: u16, height: u16, overlays: &[OverlayItem]) {
    crate::player_dirty::composite_overlays_in_rect(buf, 0, 0, width, height, overlays);
}
