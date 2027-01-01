//! Dirty-rect merging and overlay patch staging/compositing for `WindowedPlayer`.

use crate::cpu_ops::clamp_pixel_bbox;
use crate::player_dirty::OverlayPatch;
use crate::wosc::{OverlayItem, Rect};

fn merge_pixel_rects(mut rects: Vec<[u16; 4]>) -> Vec<[u16; 4]> {
    if rects.is_empty() {
        return rects;
    }
    if rects.len() > 128 {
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
    merge_pixel_rects(rects)
}

fn rects_overlap_px(a: [u16; 4], b: [u16; 4]) -> bool {
    let ax1 = a[0].saturating_add(a[2]);
    let ay1 = a[1].saturating_add(a[3]);
    let bx1 = b[0].saturating_add(b[2]);
    let by1 = b[1].saturating_add(b[3]);
    a[0] < bx1 && b[0] < ax1 && a[1] < by1 && b[1] < ay1
}

/// Build presented patches for a partial-tile edit when overlays changed or hit any dirty tile.
/// Returns `(None, stage_copied_bytes, patch_buffer_bytes)` when `content_tiles` can be committed
/// directly to both `presented_content_rgba` and `presented_rgba`.
pub(crate) fn stage_partial_presented_patches(
    presented_content_rgba: &[u8],
    canvas_w: u16,
    canvas_h: u16,
    prev_overlays: &[OverlayItem],
    next_overlays: &[OverlayItem],
    content_tiles: &[OverlayPatch],
) -> (Option<Vec<OverlayPatch>>, u64, u64) {
    let overlay_changed = prev_overlays != next_overlays;
    let overlay_rects = if overlay_changed {
        compute_overlay_dirty_rects(prev_overlays, next_overlays, canvas_w, canvas_h)
    } else {
        Vec::new()
    };
    let canvas = Rect::new(0.0, 0.0, f64::from(canvas_w), f64::from(canvas_h));
    let any_overlay_hits_tile = next_overlays.iter().any(|ov| {
        if ov.rect.is_empty() || ov.color.a == 0 {
            return false;
        }
        let Some(ov_px) = clamp_pixel_bbox(ov.rect, canvas) else {
            return false;
        };
        content_tiles
            .iter()
            .any(|&(tx, ty, tw, th, _)| rects_overlap_px(ov_px, [tx, ty, tw, th]))
    });
    if overlay_rects.is_empty() && !any_overlay_hits_tile {
        return (None, 0, 0);
    }

    let mut combined: Vec<[u16; 4]> =
        Vec::with_capacity(content_tiles.len() + overlay_rects.len());
    for &(tx, ty, tw, th, _) in content_tiles {
        combined.push([tx, ty, tw, th]);
    }
    combined.extend_from_slice(&overlay_rects);
    let merged = merge_pixel_rects(combined);

    let canvas_stride = usize::from(canvas_w) * 4;
    let mut patches = Vec::with_capacity(merged.len());
    let mut stage_copied = 0u64;
    let mut patch_bytes = 0u64;

    for [rx, ry, rw, rh] in merged {
        let patch_stride = usize::from(rw) * 4;
        let patch_len = patch_stride * usize::from(rh);
        let mut patch = if let Some((_, _, _, _, tile_buf)) = content_tiles
            .iter()
            .find(|&&(tx, ty, tw, th, _)| tx == rx && ty == ry && tw == rw && th == rh)
        {
            stage_copied = stage_copied.saturating_add(tile_buf.len() as u64);
            tile_buf.clone()
        } else {
            let mut buf = vec![0u8; patch_len];
            for row in 0..usize::from(rh) {
                let src_off = (usize::from(ry) + row) * canvas_stride + usize::from(rx) * 4;
                let dst_off = row * patch_stride;
                buf[dst_off..dst_off + patch_stride]
                    .copy_from_slice(&presented_content_rgba[src_off..src_off + patch_stride]);
            }
            stage_copied = stage_copied.saturating_add(patch_len as u64);
            for &(tx, ty, tw, th, ref tile_buf) in content_tiles {
                let ix0 = rx.max(tx);
                let iy0 = ry.max(ty);
                let ix1 = rx.saturating_add(rw).min(tx.saturating_add(tw));
                let iy1 = ry.saturating_add(rh).min(ty.saturating_add(th));
                if ix1 <= ix0 || iy1 <= iy0 {
                    continue;
                }
                let copy_w = usize::from(ix1 - ix0) * 4;
                let tile_stride = usize::from(tw) * 4;
                for y in iy0..iy1 {
                    let src_off =
                        usize::from(y - ty) * tile_stride + usize::from(ix0 - tx) * 4;
                    let dst_off =
                        usize::from(y - ry) * patch_stride + usize::from(ix0 - rx) * 4;
                    buf[dst_off..dst_off + copy_w]
                        .copy_from_slice(&tile_buf[src_off..src_off + copy_w]);
                }
                stage_copied =
                    stage_copied.saturating_add((copy_w * usize::from(iy1 - iy0)) as u64);
            }
            buf
        };
        composite_overlays_in_rect(&mut patch, rx, ry, rw, rh, next_overlays);
        patch_bytes = patch_bytes.saturating_add(patch.len() as u64);
        patches.push((rx, ry, rw, rh, patch));
    }

    (Some(patches), stage_copied, patch_bytes)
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
