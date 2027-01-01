//! CPU resource store (fonts, 3-tier glyph cache, RGBA8 images), LRU budget, and render telemetry.

use std::collections::{BTreeMap, BTreeSet, HashMap};
use std::sync::Arc;

use serde::{Deserialize, Serialize};
use vello_common::kurbo::BezPath;
use vello_common::pixmap::Pixmap;

use crate::cpu_ops::{bytes_to_pixmap, premultiply_rgba};
use crate::error::RasterError;
use crate::glyph_cache::{DesignOutlineKey, GlyphCache};
use crate::hash::sha256_chunks;
use crate::wosc::*;

pub const DEFAULT_MAX_IMAGE_BYTES: usize = 64 * 1024 * 1024;
pub const DEFAULT_MAX_GLYPH_ENTRIES: usize = 8_192;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct AssetBudget {
    pub max_image_bytes: usize,
    pub max_glyph_entries: usize,
}

impl Default for AssetBudget {
    fn default() -> Self {
        Self {
            max_image_bytes: DEFAULT_MAX_IMAGE_BYTES,
            max_glyph_entries: DEFAULT_MAX_GLYPH_ENTRIES,
        }
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct AssetStats {
    pub current_image_bytes: usize,
    pub peak_image_bytes: usize,
    pub resident_images: usize,
    pub evicted_images: u64,
    pub glyph_cache_entries: usize,
    pub evicted_glyphs: u64,
}

#[derive(Clone, Debug)]
pub struct ImageAsset {
    pub width: u16,
    pub height: u16,
    pub straight_rgba: Vec<u8>,
    pub premul: Arc<Pixmap>,
}

#[derive(Clone, Debug)]
struct ImageEntry {
    asset: ImageAsset,
    byte_len: usize,
    last_used_tick: u64,
}

/// CPU resource store holding fonts, 3-tier glyph cache, and decoded RGBA8 images with LRU budget.
pub struct AssetStore {
    pub glyphs: GlyphCache,
    images: HashMap<(u64, u64), ImageEntry>,
    image_fingerprints: HashMap<(u64, u64), [u8; 32]>,
    image_byte_lens: HashMap<(u64, u64), usize>,
    pinned_images: BTreeSet<(u64, u64)>,
    pinned_glyphs: BTreeSet<(u64, u64, u32)>,
    staged_images: BTreeSet<(u64, u64)>,
    staged_glyphs: BTreeSet<(u64, u64, u32)>,
    budget: AssetBudget,
    access_tick: u64,
    current_image_bytes: usize,
    peak_image_bytes: usize,
    evicted_images: u64,
}

impl Default for AssetStore {
    fn default() -> Self {
        Self::new()
    }
}

impl AssetStore {
    pub fn new() -> Self {
        Self {
            glyphs: GlyphCache::new(),
            images: HashMap::new(),
            image_fingerprints: HashMap::new(),
            image_byte_lens: HashMap::new(),
            pinned_images: BTreeSet::new(),
            pinned_glyphs: BTreeSet::new(),
            staged_images: BTreeSet::new(),
            staged_glyphs: BTreeSet::new(),
            budget: AssetBudget::default(),
            access_tick: 0,
            current_image_bytes: 0,
            peak_image_bytes: 0,
            evicted_images: 0,
        }
    }

    fn next_tick(&mut self) -> u64 {
        self.access_tick = self.access_tick.wrapping_add(1);
        self.access_tick
    }

    fn total_image_limit(&self) -> usize {
        self.budget.max_image_bytes.saturating_mul(2)
    }

    fn is_image_protected(&self, key: &(u64, u64)) -> bool {
        self.pinned_images.contains(key) || self.staged_images.contains(key)
    }

    fn protected_image_bytes(&self) -> usize {
        self.images
            .iter()
            .filter(|(k, _)| self.is_image_protected(k))
            .map(|(_, e)| e.byte_len)
            .fold(0usize, usize::saturating_add)
    }

    /// Pin staged candidate frame resources so prefetching cannot evict them before commit/discard.
    pub(crate) fn set_staged_pins(
        &mut self,
        active_refs: &BTreeSet<ResourceRef>,
        active_glyphs: &BTreeSet<(u64, u64, u32)>,
    ) {
        self.staged_images.clear();
        for r in active_refs {
            if r.kind == ResourceKind::Image {
                self.staged_images.insert((r.id, r.version));
            }
        }
        self.staged_glyphs = active_glyphs.clone();
        let staged_imgs: Vec<(u64, u64)> = self.staged_images.iter().copied().collect();
        for (id, ver) in staged_imgs {
            if self.images.contains_key(&(id, ver)) {
                self.touch_image(id, ver);
            }
        }
    }

    /// Pin only newly added staged resources for an `O(Δ)` local delta (`committed` pins remain active).
    pub(crate) fn set_staged_pins_delta(
        &mut self,
        added_refs: &BTreeSet<ResourceRef>,
        extra_pinned_refs: &BTreeSet<ResourceRef>,
        added_glyphs: &BTreeSet<(u64, u64, u32)>,
    ) {
        self.staged_images.clear();
        for r in added_refs.iter().chain(extra_pinned_refs.iter()) {
            if r.kind == ResourceKind::Image {
                self.staged_images.insert((r.id, r.version));
            }
        }
        self.staged_glyphs = added_glyphs.clone();
        let staged_imgs: Vec<(u64, u64)> = self.staged_images.iter().copied().collect();
        for (id, ver) in staged_imgs {
            if self.images.contains_key(&(id, ver)) {
                self.touch_image(id, ver);
            }
        }
    }

    pub(crate) fn clear_staged_pins(&mut self) {
        self.staged_images.clear();
        self.staged_glyphs.clear();
    }

    fn evict_unpinned_images_to(&mut self, target_bytes: usize) -> Vec<(u64, u64)> {
        let mut evicted_keys = Vec::new();
        if self.current_image_bytes > target_bytes {
            let mut candidates: Vec<(u64, (u64, u64))> = self
                .images
                .iter()
                .filter(|(k, _)| !self.is_image_protected(k))
                .map(|(&k, e)| (e.last_used_tick, k))
                .collect();
            candidates.sort_by_key(|&(tick, key)| (tick, key));
            for (_, key) in candidates {
                if self.current_image_bytes <= target_bytes {
                    break;
                }
                if let Some(removed) = self.images.remove(&key) {
                    self.current_image_bytes =
                        self.current_image_bytes.saturating_sub(removed.byte_len);
                    self.evicted_images = self.evicted_images.saturating_add(1);
                    evicted_keys.push(key);
                }
            }
        }
        evicted_keys
    }

    pub fn budget(&self) -> AssetBudget {
        self.budget
    }

    pub fn set_budget(&mut self, budget: AssetBudget) {
        self.budget = budget;
    }

    pub fn stats(&self) -> AssetStats {
        let g = self.glyphs.stats();
        AssetStats {
            current_image_bytes: self.current_image_bytes,
            peak_image_bytes: self.peak_image_bytes,
            resident_images: self.images.len(),
            evicted_images: self.evicted_images,
            glyph_cache_entries: g.total_entries,
            evicted_glyphs: g.evicted_glyphs,
        }
    }

    pub fn register_font_ttf(
        &mut self,
        face_id: u64,
        face_version: u64,
        bytes: Vec<u8>,
    ) -> Result<(), RasterError> {
        self.glyphs.register_font_ttf(face_id, face_version, bytes)
    }

    pub fn register_glyph_outline(
        &mut self,
        key: DesignOutlineKey,
        path: BezPath,
        units_per_em: u16,
    ) -> Result<(), RasterError> {
        self.glyphs.register_glyph_outline(key, path, units_per_em)
    }

    pub fn register_image_rgba(
        &mut self,
        img_id: u64,
        img_ver: u64,
        width: u16,
        height: u16,
        straight_rgba: Vec<u8>,
    ) -> Result<(), RasterError> {
        self.register_image_rgba_with_evictions(img_id, img_ver, width, height, straight_rgba)
            .map(|_| ())
    }

    pub(crate) fn register_image_rgba_with_evictions(
        &mut self,
        img_id: u64,
        img_ver: u64,
        width: u16,
        height: u16,
        straight_rgba: Vec<u8>,
    ) -> Result<Vec<(u64, u64)>, RasterError> {
        let want = usize::from(width) * usize::from(height) * 4;
        if width == 0 || height == 0 || straight_rgba.len() != want {
            return Err(RasterError::InvalidImage(format!(
                "invalid image {width}x{height} len={}",
                straight_rgba.len()
            )));
        }
        let key = (img_id, img_ver);
        let fp = sha256_chunks(&[&width.to_le_bytes(), &height.to_le_bytes(), &straight_rgba]);
        if let Some(&existing_fp) = self.image_fingerprints.get(&key) {
            if existing_fp != fp {
                return Err(RasterError::ResourceConflict(format!(
                    "image ({img_id}, {img_ver}) already registered with different content"
                )));
            }
            if self.images.contains_key(&key) {
                self.touch_image(img_id, img_ver);
                return Ok(Vec::new());
            }
        }
        let byte_len = straight_rgba
            .len()
            .checked_add(want)
            .ok_or_else(|| RasterError::BudgetExceeded("image byte length overflow".into()))?;
        if byte_len > self.budget.max_image_bytes {
            return Err(RasterError::BudgetExceeded(format!(
                "image ({img_id}, {img_ver}) requires {byte_len} bytes > budget {}",
                self.budget.max_image_bytes
            )));
        }
        let total_image_limit = self.total_image_limit();
        let protected_bytes = self.protected_image_bytes();
        if protected_bytes.saturating_add(byte_len) > total_image_limit {
            return Err(RasterError::BudgetExceeded(format!(
                "image ({img_id}, {img_ver}) requires {byte_len} bytes with protected {protected_bytes} > total limit {total_image_limit}"
            )));
        }
        let mut evicted_keys = Vec::new();
        if self.current_image_bytes.saturating_add(byte_len) > total_image_limit {
            let target = total_image_limit.saturating_sub(byte_len);
            evicted_keys = self.evict_unpinned_images_to(target);
            if self.current_image_bytes.saturating_add(byte_len) > total_image_limit {
                return Err(RasterError::BudgetExceeded(format!(
                    "image ({img_id}, {img_ver}) requires {byte_len} bytes with resident {} > total limit {total_image_limit}",
                    self.current_image_bytes
                )));
            }
        }
        let premul = premultiply_rgba(&straight_rgba);
        let pm = Arc::new(bytes_to_pixmap(width, height, premul));
        let tick = self.next_tick();
        self.image_fingerprints.insert(key, fp);
        self.image_byte_lens.insert(key, byte_len);
        self.images.insert(
            key,
            ImageEntry {
                asset: ImageAsset {
                    width,
                    height,
                    straight_rgba,
                    premul: pm,
                },
                byte_len,
                last_used_tick: tick,
            },
        );
        self.current_image_bytes = self.current_image_bytes.saturating_add(byte_len);
        self.peak_image_bytes = self.peak_image_bytes.max(self.current_image_bytes);
        Ok(evicted_keys)
    }

    /// Byte footprint of a single `ResourceKind::Image` entry (0 if non-image or never registered).
    pub(crate) fn image_byte_len(&self, r: ResourceRef) -> usize {
        if r.kind != ResourceKind::Image {
            return 0;
        }
        self.images
            .get(&(r.id, r.version))
            .map(|e| e.byte_len)
            .or_else(|| self.image_byte_lens.get(&(r.id, r.version)).copied())
            .unwrap_or(0)
    }

    /// Total byte footprint of unique `ResourceKind::Image` entries in `active_refs`
    /// (retaining sizes for previously seen evicted images).
    pub fn active_image_bytes(&self, active_refs: &BTreeSet<ResourceRef>) -> usize {
        let mut total = 0usize;
        for &r in active_refs {
            total = total.saturating_add(self.image_byte_len(r));
        }
        total
    }

    pub fn has_image(&self, id: u64, version: u64) -> bool {
        self.images.contains_key(&(id, version))
    }

    pub fn touch_image(&mut self, id: u64, version: u64) {
        let tick = self.next_tick();
        if let Some(entry) = self.images.get_mut(&(id, version)) {
            entry.last_used_tick = tick;
        }
    }

    pub fn image(&self, id: u64, version: u64) -> Option<&ImageAsset> {
        self.images.get(&(id, version)).map(|e| &e.asset)
    }

    #[cfg(any(feature = "gpu", feature = "webgpu"))]
    pub(crate) fn iter_images(&self) -> impl Iterator<Item = ((u64, u64), &ImageAsset)> {
        self.images.iter().map(|(&k, v)| (k, &v.asset))
    }

    /// Clear staged pins, replace committed pins with `active_refs`/`active_glyphs`, and evict
    /// LRU unpinned images/glyphs until within budget. Returns evicted image keys.
    pub fn reconcile_resident_resources(
        &mut self,
        active_refs: &BTreeSet<ResourceRef>,
        active_glyphs: &BTreeSet<(u64, u64, u32)>,
    ) -> Vec<(u64, u64)> {
        self.clear_staged_pins();
        self.pinned_images.clear();
        for r in active_refs {
            if r.kind == ResourceKind::Image {
                self.pinned_images.insert((r.id, r.version));
            }
        }
        self.pinned_glyphs = active_glyphs.clone();

        let pinned_imgs: Vec<(u64, u64)> = self.pinned_images.iter().copied().collect();
        for (id, ver) in pinned_imgs {
            if self.images.contains_key(&(id, ver)) {
                self.touch_image(id, ver);
            }
        }

        let evicted_keys = self.evict_unpinned_images_to(self.budget.max_image_bytes);
        self.glyphs
            .reconcile(self.budget.max_glyph_entries, &self.pinned_glyphs);
        evicted_keys
    }

    /// Incrementally update committed pins for an `O(Δ)` local delta and reconcile LRU budgets.
    #[allow(clippy::too_many_arguments)]
    pub(crate) fn reconcile_resident_resources_delta(
        &mut self,
        added_refs: &BTreeSet<ResourceRef>,
        removed_refs: &BTreeSet<ResourceRef>,
        prev_extra_refs: &BTreeSet<ResourceRef>,
        next_extra_refs: &BTreeSet<ResourceRef>,
        added_glyphs: &BTreeSet<(u64, u64, u32)>,
        removed_glyphs: &BTreeSet<(u64, u64, u32)>,
        touched_images: &BTreeSet<(u64, u64)>,
    ) -> Vec<(u64, u64)> {
        self.clear_staged_pins();
        for r in removed_refs.iter().chain(prev_extra_refs.iter()) {
            if r.kind == ResourceKind::Image {
                self.pinned_images.remove(&(r.id, r.version));
            }
        }
        for r in added_refs.iter().chain(next_extra_refs.iter()) {
            if r.kind == ResourceKind::Image {
                self.pinned_images.insert((r.id, r.version));
            }
        }
        for g in removed_glyphs {
            self.pinned_glyphs.remove(g);
        }
        for g in added_glyphs {
            self.pinned_glyphs.insert(*g);
        }
        for &(id, ver) in touched_images {
            if self.images.contains_key(&(id, ver)) {
                self.touch_image(id, ver);
            }
        }
        let evicted_keys = self.evict_unpinned_images_to(self.budget.max_image_bytes);
        self.glyphs
            .reconcile(self.budget.max_glyph_entries, &self.pinned_glyphs);
        evicted_keys
    }

    /// Reconcile unpinned images and glyphs back to budget, protecting committed ∪ staged pins.
    pub fn reconcile_to_pinned(&mut self) -> Vec<(u64, u64)> {
        let evicted_keys = self.evict_unpinned_images_to(self.budget.max_image_bytes);
        if self.staged_glyphs.is_empty() {
            self.glyphs
                .reconcile(self.budget.max_glyph_entries, &self.pinned_glyphs);
        } else {
            let protected = &self.pinned_glyphs | &self.staged_glyphs;
            self.glyphs
                .reconcile(self.budget.max_glyph_entries, &protected);
        }
        evicted_keys
    }

    pub fn has_resource(&self, r: ResourceRef) -> bool {
        match r.kind {
            ResourceKind::FontFace => self.glyphs.has_font(r.id, r.version),
            ResourceKind::GlyphOutline => {
                self.glyphs.has_font(r.id, r.version) || self.glyphs.has_glyph(r.id, r.version, 0)
            }
            ResourceKind::Image => self.has_image(r.id, r.version),
        }
    }

    /// Collect all resource references implied by a node's draw op.
    pub fn collect_op_resource_refs(op: &DrawOp, out: &mut BTreeSet<ResourceRef>) {
        match op {
            DrawOp::PatternRect {
                img_id, img_ver, ..
            }
            | DrawOp::Image {
                img_id, img_ver, ..
            }
            | DrawOp::ImageFrame {
                img_id, img_ver, ..
            }
            | DrawOp::BitmapGlyph {
                img_id, img_ver, ..
            } => {
                out.insert(ResourceRef::image(*img_id, *img_ver));
            }
            DrawOp::ImageRow { images, .. } => {
                for &(id, ver) in images {
                    out.insert(ResourceRef::image(id, ver));
                }
            }
            DrawOp::Glyphs {
                face_id, face_ver, ..
            } => {
                out.insert(ResourceRef::font_face(*face_id, *face_ver));
            }
            _ => {}
        }
    }

    /// Collect all unique `(face_id, face_ver, glyph_id)` tuples referenced by `DrawOp::Glyphs`.
    pub fn collect_op_active_glyphs(op: &DrawOp, out: &mut BTreeSet<(u64, u64, u32)>) {
        if let DrawOp::Glyphs {
            face_id,
            face_ver,
            glyphs,
            ..
        } = op
        {
            for g in glyphs {
                out.insert((*face_id, *face_ver, g.glyph_id));
            }
        }
    }

    /// Verify every image/font/glyph referenced by a node's draw op is registered.
    pub fn collect_missing_for_op(&self, op: &DrawOp, missing: &mut Vec<ResourceRef>) {
        let mut push_unique = |r: ResourceRef| {
            if !missing.contains(&r) {
                missing.push(r);
            }
        };
        match op {
            DrawOp::PatternRect {
                img_id, img_ver, ..
            }
            | DrawOp::Image {
                img_id, img_ver, ..
            }
            | DrawOp::ImageFrame {
                img_id, img_ver, ..
            }
            | DrawOp::BitmapGlyph {
                img_id, img_ver, ..
            } => {
                if !self.has_image(*img_id, *img_ver) {
                    push_unique(ResourceRef::image(*img_id, *img_ver));
                }
            }
            DrawOp::ImageRow { images, .. } => {
                for &(id, ver) in images {
                    if !self.has_image(id, ver) {
                        push_unique(ResourceRef::image(id, ver));
                    }
                }
            }
            DrawOp::Glyphs {
                face_id,
                face_ver,
                glyphs,
                ..
            } => {
                for g in glyphs {
                    if !self.glyphs.has_glyph(*face_id, *face_ver, g.glyph_id) {
                        push_unique(ResourceRef::font_face(*face_id, *face_ver));
                        break;
                    }
                }
            }
            _ => {}
        }
    }
}

/// Allocation & semantic execution metrics collected per render call.
#[derive(Debug, Clone, Default)]
pub struct RenderMetrics {
    pub peak_mask_bytes: u64,
    pub peak_staging_bytes: u64,
    pub peak_alloc_bytes: u64,
    pub mask_count: u32,
    pub luma_mask_count: u32,
    pub alpha_mask_count: u32,
    pub gradient_halfplane_count: u32,
    pub glyphs_drawn: u32,
    pub visited_nodes: u32,
    pub op_draw_counts: [u32; 27],
}

impl RenderMetrics {
    pub fn merge_from(&mut self, other: &Self) {
        self.peak_mask_bytes = self.peak_mask_bytes.max(other.peak_mask_bytes);
        self.peak_staging_bytes = self.peak_staging_bytes.max(other.peak_staging_bytes);
        self.peak_alloc_bytes = self.peak_alloc_bytes.max(other.peak_alloc_bytes);
        self.mask_count += other.mask_count;
        self.luma_mask_count += other.luma_mask_count;
        self.alpha_mask_count += other.alpha_mask_count;
        self.gradient_halfplane_count += other.gradient_halfplane_count;
        self.glyphs_drawn += other.glyphs_drawn;
        self.visited_nodes = self.visited_nodes.saturating_add(other.visited_nodes);
        for (a, b) in self
            .op_draw_counts
            .iter_mut()
            .zip(other.op_draw_counts.iter())
        {
            *a += *b;
        }
    }
}

/// Read-only view of retained tables passed into the CPU rasterizer.
pub struct SceneView<'a> {
    pub spatials: &'a BTreeMap<u32, Mat2D>,
    pub clips: &'a BTreeMap<u32, ClipSpec>,
    pub styles: &'a BTreeMap<u32, StyleSpec>,
    pub nodes: &'a [&'a DrawNode],
}
