//! `wasm-bindgen` browser host exporting `VelloWebHost` backed by Vello WebGL2 or CPU,
//! with true two-phase host-confirmed presentation and granular cost telemetry.

use serde_json::{Value, json};
use wasm_bindgen::{Clamped, prelude::*};
use web_sys::{CanvasRenderingContext2d, HtmlCanvasElement, ImageData};

use crate::asset_store::AssetBudget;
use crate::error::RasterError;
use crate::player::{ApplyOutcome, FaultHook, StageRenderOutcome, WindowedPlayer};
#[cfg(all(feature = "gpu", target_arch = "wasm32"))]
use crate::player::{CommitStats, StagedFrame, StagedTables};
use crate::test_scenes::build_test_frame;
use crate::wosc::*;
use crate::wosc_decode::decode_wosc_frame;
use crate::wosc_encode::encode_wosc_frame;

#[cfg(all(feature = "gpu", target_arch = "wasm32"))]
use crate::gpu::WebGl2Backend;

#[wasm_bindgen]
pub fn wasmoffice_raster_wosc_version() -> u32 {
    WOSC_VERSION
}

enum HostBackend {
    Cpu,
    #[cfg(all(feature = "gpu", target_arch = "wasm32"))]
    WebGl2(Option<Box<WebGl2Backend>>),
}

#[cfg(all(feature = "gpu", target_arch = "wasm32"))]
struct PendingGpuFrame {
    staged: StagedFrame,
    commit: CommitStats,
}

#[cfg(not(all(feature = "gpu", target_arch = "wasm32")))]
struct PendingGpuFrame;

#[wasm_bindgen]
pub struct VelloWebHost {
    player: WindowedPlayer,
    backend: HostBackend,
    pending_gpu: Option<PendingGpuFrame>,
    device_epoch: u32,
    paused: bool,
}

#[wasm_bindgen]
impl VelloWebHost {
    pub fn new_cpu(width: u16, height: u16) -> Self {
        Self {
            player: WindowedPlayer::new(width, height),
            backend: HostBackend::Cpu,
            pending_gpu: None,
            device_epoch: 0,
            paused: false,
        }
    }

    #[cfg(all(feature = "gpu", target_arch = "wasm32"))]
    pub fn new_webgl2(
        canvas: HtmlCanvasElement,
        width: u16,
        height: u16,
    ) -> Result<VelloWebHost, JsValue> {
        let gpu = WebGl2Backend::new(&canvas, width, height)
            .map_err(|e| JsValue::from_str(&e))?;
        Ok(Self {
            player: WindowedPlayer::new(width, height),
            backend: HostBackend::WebGl2(Some(Box::new(gpu))),
            pending_gpu: None,
            device_epoch: 0,
            paused: false,
        })
    }

    pub fn backend_name(&self) -> String {
        match &self.backend {
            HostBackend::Cpu => "cpu".into(),
            #[cfg(all(feature = "gpu", target_arch = "wasm32"))]
            HostBackend::WebGl2(_) => "webgl2".into(),
        }
    }

    pub fn device_epoch(&self) -> u32 {
        self.device_epoch
    }

    pub fn presented_generation(&self) -> u64 {
        self.player.presented_generation()
    }

    pub fn presented_doc_version(&self) -> u64 {
        self.player.presented_doc_version()
    }

    pub fn resident_nodes(&self) -> u32 {
        self.player.resident_nodes() as u32
    }

    pub fn is_paused(&self) -> bool {
        self.paused
    }

    fn evict_gpu_images(&mut self, evicted: &[(u64, u64)]) {
        #[cfg(all(feature = "gpu", target_arch = "wasm32"))]
        if !evicted.is_empty()
            && let HostBackend::WebGl2(Some(gpu)) = &mut self.backend
        {
            gpu.evict_images(evicted);
        }
        #[cfg(not(all(feature = "gpu", target_arch = "wasm32")))]
        let _ = evicted;
    }

    pub fn set_asset_budget(&mut self, max_image_bytes: u32, max_glyph_entries: u32) {
        let evicted = self.player.set_asset_budget_with_evictions(AssetBudget {
            max_image_bytes: max_image_bytes as usize,
            max_glyph_entries: max_glyph_entries as usize,
        });
        self.evict_gpu_images(&evicted);
    }

    pub fn register_font_ttf(
        &mut self,
        face_id: u64,
        face_version: u64,
        ttf_bytes: &[u8],
    ) -> Result<(), JsValue> {
        self.player
            .assets
            .register_font_ttf(face_id, face_version, ttf_bytes.to_vec())
            .map_err(|e| JsValue::from_str(&e.to_string()))
    }

    pub fn register_image_rgba(
        &mut self,
        image_id: u64,
        image_version: u64,
        width: u32,
        height: u32,
        rgba: &[u8],
    ) -> Result<(), JsValue> {
        let w = u16::try_from(width).map_err(|_| JsValue::from_str("image width > u16::MAX"))?;
        let h = u16::try_from(height).map_err(|_| JsValue::from_str("image height > u16::MAX"))?;
        let evicted = self
            .player
            .assets
            .register_image_rgba_with_evictions(image_id, image_version, w, h, rgba.to_vec())
            .map_err(|e| JsValue::from_str(&e.to_string()))?;
        self.evict_gpu_images(&evicted);
        #[cfg(all(feature = "gpu", target_arch = "wasm32"))]
        if let HostBackend::WebGl2(Some(gpu)) = &mut self.backend
            && !gpu.has_image(image_id, image_version)
        {
            gpu.upload_image(image_id, image_version, w, h, rgba)
                .map_err(|e| JsValue::from_str(&e))?;
        }
        Ok(())
    }

    pub fn set_fault_hook(&mut self, kind: &str, region_id: u64) -> Result<(), JsValue> {
        self.player.fault_hook = match kind {
            "none" => FaultHook::None,
            "alloc" => FaultHook::FailOnAlloc,
            "draw" => FaultHook::FailOnRegionDraw(region_id),
            "commit" => FaultHook::FailOnCommit,
            other => return Err(JsValue::from_str(&format!("unknown fault hook: {other}"))),
        };
        Ok(())
    }

    /// Release GPU resources on simulated device loss without corrupting scene state or generation.
    pub fn simulate_device_lost(&mut self) {
        self.discard_staged_presentation();
        self.device_epoch = self.device_epoch.wrapping_add(1);
        self.paused = true;
        #[cfg(all(feature = "gpu", target_arch = "wasm32"))]
        if let HostBackend::WebGl2(slot) = &mut self.backend
            && let Some(mut gpu) = slot.take()
        {
            gpu.destroy_gl_resources();
        }
    }

    /// Recreate the WebGL2 renderer on a fresh `device_epoch`, unpause, and cold-redraw.
    #[cfg(all(feature = "gpu", target_arch = "wasm32"))]
    pub fn rebuild_webgl2(&mut self, canvas: HtmlCanvasElement) -> Result<(), JsValue> {
        self.discard_staged_presentation();
        if let HostBackend::WebGl2(slot) = &mut self.backend
            && let Some(mut old) = slot.take()
        {
            old.destroy_gl_resources();
        }
        let mut gpu = WebGl2Backend::new(&canvas, self.player.width(), self.player.height())
            .map_err(|e| JsValue::from_str(&e))?;
        gpu.sync_assets(&self.player.assets)
            .map_err(|e| JsValue::from_str(&e))?;
        if self.player.has_frame() {
            let clear = self.player.clear_color();
            let snap = self.player.snapshot_for_cold_redraw();
            let sorted_nodes: Vec<&DrawNode> = snap.nodes.iter().collect();
            gpu.render_and_commit(
                &snap.spatials,
                &snap.clips,
                &snap.styles,
                &sorted_nodes,
                &snap.overlays,
                &mut self.player.assets,
                clear,
                None,
                false,
                false,
            )
            .map_err(|e| JsValue::from_str(&e.to_string()))?;
        }
        self.backend = HostBackend::WebGl2(Some(Box::new(gpu)));
        self.device_epoch = self.device_epoch.wrapping_add(1);
        self.paused = false;
        Ok(())
    }

    /// Cold-redraw onto a 2D canvas and switch to CPU only after `put_image_data` succeeds.
    pub fn rebuild_cpu(&mut self, ctx: &CanvasRenderingContext2d) -> Result<u32, JsValue> {
        self.discard_staged_presentation();
        let copied_bytes = if self.player.has_frame() {
            let (content_rgba, presented_rgba, _) = self
                .player
                .render_full_cold_split()
                .map_err(|e| JsValue::from_str(&e.to_string()))?;
            let data = ImageData::new_with_u8_clamped_array_and_sh(
                Clamped(&presented_rgba),
                u32::from(self.player.width()),
                u32::from(self.player.height()),
            )?;
            ctx.put_image_data(&data, 0.0, 0.0)?;
            let bytes = presented_rgba.len() as u32;
            self.player
                .install_cold_presented(content_rgba, presented_rgba);
            bytes
        } else {
            0
        };
        #[cfg(all(feature = "gpu", target_arch = "wasm32"))]
        if let HostBackend::WebGl2(slot) = &mut self.backend
            && let Some(mut old) = slot.take()
        {
            old.destroy_gl_resources();
        }
        self.backend = HostBackend::Cpu;
        self.device_epoch = self.device_epoch.wrapping_add(1);
        self.paused = false;
        Ok(copied_bytes)
    }

    /// Phase 1: Validate and render a WOSC frame into staging without committing or blitting default FB.
    pub fn stage_wosc_frame(
        &mut self,
        frame_bytes: &[u8],
        expected_epoch: u32,
    ) -> Result<String, JsValue> {
        if expected_epoch != self.device_epoch {
            return Ok(json!({
                "status": "StaleEpoch",
                "expected_epoch": self.device_epoch,
                "got_epoch": expected_epoch,
            })
            .to_string());
        }
        if self.paused {
            return Ok(json!({
                "status": "Paused",
                "device_epoch": self.device_epoch,
            })
            .to_string());
        }

        self.player.clear_pending_without_reconcile();
        self.pending_gpu = None;
        #[cfg(all(feature = "gpu", target_arch = "wasm32"))]
        if let HostBackend::WebGl2(Some(gpu)) = &mut self.backend {
            gpu.discard_staged();
        }

        let frame = match decode_wosc_frame(frame_bytes) {
            Ok(f) => f,
            Err(err) => {
                self.player.assets.clear_staged_pins();
                let evicted = self.player.assets.reconcile_to_pinned();
                self.evict_gpu_images(&evicted);
                return Ok(json!({
                    "status": "Rejected",
                    "reason": err.to_string(),
                })
                .to_string());
            }
        };

        let backend_name = self.backend_name();
        let mut evicted_on_fail = Vec::new();
        let payload = match &mut self.backend {
            HostBackend::Cpu => match self.player.stage_and_render_frame(&frame) {
                Ok(outcome) => stage_outcome_json(outcome, &backend_name),
                Err(err) => json!({ "status": "Fault", "reason": err.to_string() }),
            },
            #[cfg(all(feature = "gpu", target_arch = "wasm32"))]
            HostBackend::WebGl2(slot) => {
                match stage_frame_webgl2(&mut self.player, slot, &frame) {
                    Ok(Ok(pending)) => {
                        let js = json!({
                            "status": "Staged",
                            "generation": pending.staged.target_gen.to_string(),
                            "doc_version": pending.staged.doc_ver.to_string(),
                            "resident_nodes": pending.staged.resident_nodes(self.player.resident_nodes()),
                            "dirty_tiles": pending.commit.dirty_tiles,
                            "total_tiles": pending.staged.total_tiles,
                            "redrawn_pixels": pending.commit.redrawn_pixels,
                            "gpu_redrawn_pixels": pending.commit.gpu_redrawn_pixels,
                            "copied_bytes": pending.commit.copied_bytes,
                            "visited_nodes": pending.commit.visited_nodes,
                            "sorted_nodes": pending.commit.sorted_nodes,
                            "prepare_visited_nodes": pending.commit.prepare_visited_nodes,
                            "dirty_sorted_nodes": pending.commit.dirty_sorted_nodes,
                            "raster_visited_nodes": pending.commit.raster_visited_nodes,
                            "overlay_only": pending.commit.overlay_only,
                            "peak_mask_bytes": pending.commit.peak_mask_bytes,
                            "peak_staging_bytes": pending.commit.peak_staging_bytes,
                            "peak_alloc_bytes": pending.commit.peak_alloc_bytes,
                            "backend": backend_name,
                        });
                        self.pending_gpu = Some(pending);
                        js
                    }
                    Ok(Err(outcome)) => {
                        if matches!(outcome, ApplyOutcome::Rejected { .. }) {
                            self.player.assets.clear_staged_pins();
                            evicted_on_fail = self.player.assets.reconcile_to_pinned();
                        }
                        apply_outcome_json(outcome, &backend_name)
                    }
                    Err(err) => {
                        self.player.assets.clear_staged_pins();
                        evicted_on_fail = self.player.assets.reconcile_to_pinned();
                        json!({ "status": "Fault", "reason": err.to_string() })
                    }
                }
            }
        };
        self.evict_gpu_images(&evicted_on_fail);
        Ok(payload.to_string())
    }

    /// Phase 2a (CPU): Publish the staged candidate pixels to a 2D canvas without advancing generation.
    pub fn present_staged_to_2d_context(
        &self,
        ctx: &CanvasRenderingContext2d,
    ) -> Result<u32, JsValue> {
        let width = self.player.width();
        if let Some(rgba) = self.player.pending_rgba() {
            let data = ImageData::new_with_u8_clamped_array_and_sh(
                Clamped(rgba),
                u32::from(width),
                u32::from(self.player.height()),
            )?;
            ctx.put_image_data(&data, 0.0, 0.0)?;
            return Ok(rgba.len() as u32);
        }
        let patches = self
            .player
            .pending_overlay_patches()
            .ok_or_else(|| JsValue::from_str("no staged cpu frame"))?;
        if patches.is_empty() {
            return Ok(0);
        }
        if patches.len() == 1 {
            let (x, y, pw, ph, ref rgba) = patches[0];
            let data = ImageData::new_with_u8_clamped_array_and_sh(
                Clamped(rgba.as_slice()),
                u32::from(pw),
                u32::from(ph),
            )?;
            ctx.put_image_data(&data, f64::from(x), f64::from(y))?;
            return Ok(rgba.len() as u32);
        }
        // Coalesce multiple overlay patches into one bounding-box upload so a throwing putImageData
        // cannot leave the 2D canvas half-updated.
        let mut bx0 = patches[0].0;
        let mut by0 = patches[0].1;
        let mut bx1 = patches[0].0.saturating_add(patches[0].2);
        let mut by1 = patches[0].1.saturating_add(patches[0].3);
        for &(x, y, pw, ph, _) in &patches[1..] {
            bx0 = bx0.min(x);
            by0 = by0.min(y);
            bx1 = bx1.max(x.saturating_add(pw));
            by1 = by1.max(y.saturating_add(ph));
        }
        let bw = bx1 - bx0;
        let bh = by1 - by0;
        let dst_stride = usize::from(bw) * 4;
        let src_stride = usize::from(width) * 4;
        let base = self.player.presented_rgba();
        let mut buf = vec![0u8; dst_stride * usize::from(bh)];
        for row in 0..usize::from(bh) {
            let s = (usize::from(by0) + row) * src_stride + usize::from(bx0) * 4;
            let d = row * dst_stride;
            buf[d..d + dst_stride].copy_from_slice(&base[s..s + dst_stride]);
        }
        for &(px, py, pw, ph, ref patch) in patches {
            let p_stride = usize::from(pw) * 4;
            for row in 0..usize::from(ph) {
                let s = row * p_stride;
                let d = (usize::from(py - by0) + row) * dst_stride + usize::from(px - bx0) * 4;
                buf[d..d + p_stride].copy_from_slice(&patch[s..s + p_stride]);
            }
        }
        let data = ImageData::new_with_u8_clamped_array_and_sh(
            Clamped(buf.as_slice()),
            u32::from(bw),
            u32::from(bh),
        )?;
        ctx.put_image_data(&data, f64::from(bx0), f64::from(by0))?;
        Ok(buf.len() as u32)
    }

    /// Phase 2b (WebGL2): Blit staged FBO to default framebuffer and verify `NO_ERROR` without committing.
    /// Returns structured JSON `{"status":"Published"}` or `{"status":"Fault","reason":"..."}`.
    /// When no WebGL2 staged frame exists (including stale callbacks after CPU fallback), returns
    /// `Fault` with zero state mutation; only discards staged state when an active staged frame fails publish.
    pub fn publish_staged_webgl2(&mut self) -> Result<String, JsValue> {
        #[cfg(all(feature = "gpu", target_arch = "wasm32"))]
        if self.pending_gpu.is_some()
            && let HostBackend::WebGl2(Some(gpu)) = &mut self.backend
        {
            let fail_on_commit = matches!(self.player.fault_hook, FaultHook::FailOnCommit);
            return match gpu.publish_staged(fail_on_commit) {
                Ok(()) => Ok(json!({ "status": "Published" }).to_string()),
                Err(err) => {
                    self.discard_staged_presentation();
                    Ok(json!({ "status": "Fault", "reason": err.to_string() }).to_string())
                }
            };
        }
        Ok(json!({ "status": "Fault", "reason": "no staged webgl2 frame" }).to_string())
    }

    /// Phase 3: Commit the already-published staged frame, advance generation, and reconcile budget.
    pub fn commit_staged_presentation(&mut self, expected_epoch: u32) -> Result<String, JsValue> {
        if expected_epoch != self.device_epoch {
            return Ok(json!({
                "status": "StaleEpoch",
                "expected_epoch": self.device_epoch,
                "got_epoch": expected_epoch,
            })
            .to_string());
        }
        if self.paused {
            return Ok(json!({
                "status": "Paused",
                "device_epoch": self.device_epoch,
            })
            .to_string());
        }

        let backend_name = self.backend_name();
        let mut evicted_on_commit = Vec::new();
        let mut failed_commit = false;
        let payload = match &mut self.backend {
            HostBackend::Cpu => {
                if !self.player.has_pending() {
                    return Ok(json!({
                        "status": "Fault",
                        "reason": "no pending staged frame",
                    })
                    .to_string());
                }
                match self.player.commit_pending_with_evictions() {
                    Ok((outcome, evicted)) => {
                        evicted_on_commit = evicted;
                        apply_outcome_json(outcome, &backend_name)
                    }
                    Err(err) => {
                        failed_commit = true;
                        json!({ "status": "Fault", "reason": err.to_string() })
                    }
                }
            }
            #[cfg(all(feature = "gpu", target_arch = "wasm32"))]
            HostBackend::WebGl2(slot) => {
                if self.pending_gpu.is_none() {
                    return Ok(json!({
                        "status": "Fault",
                        "reason": "no staged webgl2 frame",
                    })
                    .to_string());
                }
                let res = (|| -> Result<(ApplyOutcome, Vec<(u64, u64)>), RasterError> {
                    let pending = self
                        .pending_gpu
                        .take()
                        .ok_or_else(|| RasterError::StateError("no staged webgl2 frame".into()))?;
                    let gpu = slot
                        .as_mut()
                        .ok_or_else(|| RasterError::StateError("webgl2 backend disposed".into()))?;
                    gpu.commit_staged()?;
                    Ok(self
                        .player
                        .commit_staged_metadata(pending.staged, pending.commit))
                })();
                match res {
                    Ok((outcome, evicted)) => {
                        evicted_on_commit = evicted;
                        apply_outcome_json(outcome, &backend_name)
                    }
                    Err(err) => {
                        failed_commit = true;
                        json!({ "status": "Fault", "reason": err.to_string() })
                    }
                }
            }
        };
        if failed_commit {
            self.discard_staged_presentation();
        } else {
            self.evict_gpu_images(&evicted_on_commit);
        }
        Ok(payload.to_string())
    }

    /// Abort a staged presentation leaving `presented_generation` and `presented_rgba` untouched.
    pub fn discard_staged_presentation(&mut self) {
        let evicted = self.player.discard_pending_with_evictions();
        self.pending_gpu = None;
        #[cfg(all(feature = "gpu", target_arch = "wasm32"))]
        if let HostBackend::WebGl2(Some(gpu)) = &mut self.backend {
            gpu.discard_staged();
        }
        self.evict_gpu_images(&evicted);
    }

    /// Convenience single-call entry point delegating to stage -> publish_webgl2 -> commit.
    pub fn apply_wosc_frame(
        &mut self,
        frame_bytes: &[u8],
        expected_epoch: u32,
    ) -> Result<String, JsValue> {
        let staged_raw = self.stage_wosc_frame(frame_bytes, expected_epoch)?;
        let Ok(parsed) = serde_json::from_str::<Value>(&staged_raw) else {
            return Ok(staged_raw);
        };
        if parsed.get("status").and_then(Value::as_str) != Some("Staged") {
            return Ok(staged_raw);
        }
        #[cfg(all(feature = "gpu", target_arch = "wasm32"))]
        if matches!(self.backend, HostBackend::WebGl2(_)) {
            let pub_raw = self.publish_staged_webgl2()?;
            let Ok(pub_parsed) = serde_json::from_str::<Value>(&pub_raw) else {
                self.discard_staged_presentation();
                return Ok(
                    json!({ "status": "Fault", "reason": "invalid webgl2 publish response" })
                        .to_string(),
                );
            };
            if pub_parsed.get("status").and_then(Value::as_str) != Some("Published") {
                return Ok(pub_raw);
            }
        }
        self.commit_staged_presentation(expected_epoch)
    }

    pub fn present_to_2d_context(&self, ctx: &CanvasRenderingContext2d) -> Result<u32, JsValue> {
        let rgba = self.read_presented_rgba()?;
        let data = ImageData::new_with_u8_clamped_array_and_sh(
            Clamped(&rgba),
            u32::from(self.player.width()),
            u32::from(self.player.height()),
        )?;
        ctx.put_image_data(&data, 0.0, 0.0)?;
        Ok(rgba.len() as u32)
    }

    pub fn read_presented_rgba(&self) -> Result<Vec<u8>, JsValue> {
        match &self.backend {
            HostBackend::Cpu => Ok(self.player.presented_rgba().to_vec()),
            #[cfg(all(feature = "gpu", target_arch = "wasm32"))]
            HostBackend::WebGl2(slot) => {
                let gpu = slot
                    .as_ref()
                    .ok_or_else(|| JsValue::from_str("webgl2 backend disposed"))?;
                gpu.read_rgba().map_err(|e| JsValue::from_str(&e))
            }
        }
    }

    pub fn build_test_scene_wosc(
        kind: &str,
        generation: u64,
        doc_version: u64,
    ) -> Result<Vec<u8>, JsValue> {
        let frame = build_test_frame(kind, generation, doc_version)
            .map_err(|e| JsValue::from_str(&e))?;
        encode_wosc_frame(&frame).map_err(|e| JsValue::from_str(&e.to_string()))
    }

    /// Explicitly release GPU/CPU resources immediately before JS `free()`.
    pub fn dispose(&mut self) {
        self.discard_staged_presentation();
        #[cfg(all(feature = "gpu", target_arch = "wasm32"))]
        if let HostBackend::WebGl2(slot) = &mut self.backend
            && let Some(mut gpu) = slot.take()
        {
            gpu.destroy_gl_resources();
        }
        self.paused = true;
    }
}

fn resource_refs_json(missing: &[ResourceRef]) -> Value {
    Value::Array(
        missing
            .iter()
            .map(|r| {
                json!({
                    "id": r.id.to_string(),
                    "version": r.version.to_string(),
                    "kind": r.kind,
                })
            })
            .collect(),
    )
}

fn stage_outcome_json(outcome: StageRenderOutcome, backend_name: &str) -> Value {
    match outcome {
        StageRenderOutcome::Ready {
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
        } => json!({
            "status": "Staged",
            "generation": generation.to_string(),
            "doc_version": doc_version.to_string(),
            "resident_nodes": resident_nodes,
            "dirty_tiles": dirty_tiles,
            "total_tiles": total_tiles,
            "redrawn_pixels": redrawn_pixels,
            "gpu_redrawn_pixels": gpu_redrawn_pixels,
            "copied_bytes": copied_bytes,
            "visited_nodes": visited_nodes,
            "sorted_nodes": sorted_nodes,
            "prepare_visited_nodes": prepare_visited_nodes,
            "dirty_sorted_nodes": dirty_sorted_nodes,
            "raster_visited_nodes": raster_visited_nodes,
            "overlay_only": overlay_only,
            "peak_mask_bytes": peak_mask_bytes,
            "peak_staging_bytes": peak_staging_bytes,
            "peak_alloc_bytes": peak_alloc_bytes,
            "backend": backend_name,
        }),
        StageRenderOutcome::NeedResync {
            expected_base,
            got_base,
        } => json!({
            "status": "NeedResync",
            "expected_base": expected_base.to_string(),
            "got_base": got_base.to_string(),
        }),
        StageRenderOutcome::WaitingForResource { missing } => json!({
            "status": "WaitingForResource",
            "missing": resource_refs_json(&missing),
        }),
        StageRenderOutcome::Rejected { reason } => json!({
            "status": "Rejected",
            "reason": reason,
        }),
    }
}

fn apply_outcome_json(outcome: ApplyOutcome, backend_name: &str) -> Value {
    match outcome {
        ApplyOutcome::Applied {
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
        } => json!({
            "status": "Applied",
            "generation": generation.to_string(),
            "doc_version": doc_version.to_string(),
            "resident_nodes": resident_nodes,
            "dirty_tiles": dirty_tiles,
            "total_tiles": total_tiles,
            "redrawn_pixels": redrawn_pixels,
            "gpu_redrawn_pixels": gpu_redrawn_pixels,
            "copied_bytes": copied_bytes,
            "visited_nodes": visited_nodes,
            "sorted_nodes": sorted_nodes,
            "prepare_visited_nodes": prepare_visited_nodes,
            "dirty_sorted_nodes": dirty_sorted_nodes,
            "raster_visited_nodes": raster_visited_nodes,
            "overlay_only": overlay_only,
            "peak_mask_bytes": peak_mask_bytes,
            "peak_staging_bytes": peak_staging_bytes,
            "peak_alloc_bytes": peak_alloc_bytes,
            "backend": backend_name,
        }),
        ApplyOutcome::NeedResync {
            expected_base,
            got_base,
        } => json!({
            "status": "NeedResync",
            "expected_base": expected_base.to_string(),
            "got_base": got_base.to_string(),
        }),
        ApplyOutcome::WaitingForResource { missing } => json!({
            "status": "WaitingForResource",
            "missing": resource_refs_json(&missing),
        }),
        ApplyOutcome::Rejected { reason } => json!({
            "status": "Rejected",
            "reason": reason,
        }),
    }
}

#[cfg(all(feature = "gpu", target_arch = "wasm32"))]
fn stage_frame_webgl2(
    player: &mut WindowedPlayer,
    slot: &mut Option<Box<WebGl2Backend>>,
    frame: &SceneFrame,
) -> Result<Result<PendingGpuFrame, ApplyOutcome>, RasterError> {
    let gpu = slot
        .as_mut()
        .ok_or_else(|| RasterError::StateError("webgl2 backend disposed".into()))?;
    let staged = match player.stage_frame(frame) {
        Ok(s) => s,
        Err(outcome) => return Ok(Err(outcome)),
    };
    let fail_on_alloc = matches!(player.fault_hook, FaultHook::FailOnAlloc);
    let fault_region = match player.fault_hook {
        FaultHook::FailOnRegionDraw(r) => Some(r),
        _ => None,
    };

    // Pass `fail_on_commit = false` during Phase 1 so `FaultHook::FailOnCommit` lets staging
    // succeed untouched and exercises the Phase 2 `publish_staged_webgl2` rollback path.
    if let StagedTables::OverlayOnly(ref overlays) = staged.tables {
        gpu.stage_overlay_only(overlays, fail_on_alloc, false)?;
        return Ok(Ok(PendingGpuFrame {
            staged,
            commit: CommitStats {
                redrawn_pixels: 0,
                gpu_redrawn_pixels: 0,
                copied_bytes: 0,
                visited_nodes: 0,
                sorted_nodes: 0,
                prepare_visited_nodes: 0,
                dirty_sorted_nodes: 0,
                raster_visited_nodes: 0,
                dirty_tiles: 0,
                overlay_only: true,
                peak_mask_bytes: 0,
                peak_staging_bytes: 0,
                peak_alloc_bytes: 0,
            },
        }));
    }

    let StagedTables::Content(ref content) = staged.tables else {
        unreachable!()
    };
    let sorted_nodes: Vec<&DrawNode> = content
        .new_sorted_ids
        .iter()
        .filter_map(|id| content.nodes.get(id))
        .collect();
    let clear = player.clear_color();
    let metrics = gpu.stage_content(
        &content.spatials,
        &content.clips,
        &content.styles,
        &sorted_nodes,
        &content.overlays,
        &mut player.assets,
        clear,
        fault_region,
        fail_on_alloc,
        false,
    )?;
    player
        .assets
        .set_staged_pins(&content.active_refs, &content.active_glyphs);
    let full_pixels = u64::from(gpu.width()) * u64::from(gpu.height());
    let total_tiles = staged.total_tiles;
    let prepare_visited_nodes = staged.prepare_visited_nodes;
    let dirty_sorted_nodes = staged.dirty_sorted_nodes;
    let raster_visited_nodes = metrics.visited_nodes;
    Ok(Ok(PendingGpuFrame {
        staged,
        commit: CommitStats {
            redrawn_pixels: full_pixels,
            gpu_redrawn_pixels: full_pixels,
            copied_bytes: 0,
            visited_nodes: prepare_visited_nodes.saturating_add(raster_visited_nodes),
            sorted_nodes: dirty_sorted_nodes,
            prepare_visited_nodes,
            dirty_sorted_nodes,
            raster_visited_nodes,
            dirty_tiles: total_tiles,
            overlay_only: false,
            peak_mask_bytes: metrics.peak_mask_bytes,
            peak_staging_bytes: metrics.peak_staging_bytes,
            peak_alloc_bytes: metrics.peak_alloc_bytes,
        },
    }))
}

impl Drop for VelloWebHost {
    fn drop(&mut self) {
        self.dispose();
    }
}
