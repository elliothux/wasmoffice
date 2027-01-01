//! Shared JSON outcome formatting for browser (`wasm`) and Node.js (`node-wasm`) hosts.
//! Serializes all 64-bit IDs, versions, and generations as unsigned decimal strings to avoid
//! IEEE-754 double precision loss across the JS/Wasm boundary.

use serde_json::{Value, json};

use crate::player::ApplyOutcome;
#[cfg(feature = "wasm")]
use crate::player::StageRenderOutcome;
use crate::wosc::ResourceRef;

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

#[cfg(feature = "wasm")]
pub(crate) fn stage_outcome_json(outcome: StageRenderOutcome, backend_name: &str) -> Value {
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

pub(crate) fn apply_outcome_json(outcome: ApplyOutcome, backend_name: &str) -> Value {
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
