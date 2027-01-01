//! Extra CLI subcommands: `check-corpus` and `render-sequence`.

use std::fs;
use std::path::{Path, PathBuf};

use serde_json::{Value, json};
use wasmoffice_raster::*;

use crate::{decode_hex, flag_opt, flag_val, flag_vals, non_white_pixels};

fn resolve_rel(base_dir: &Path, p: &str) -> PathBuf {
    let pb = PathBuf::from(p);
    if pb.is_absolute() {
        pb
    } else {
        base_dir.join(pb)
    }
}

fn register_fonts_json(
    player: &mut WindowedPlayer,
    base_dir: &Path,
    val: Option<&Value>,
) -> Result<(), String> {
    let Some(items) = val.and_then(Value::as_array) else {
        return Ok(());
    };
    for item in items {
        let (id, ver, path_str) = if let Some(spec) = item.as_str() {
            let mut parts = spec.splitn(3, ':');
            let id: u64 = parts
                .next()
                .ok_or("bad font spec")?
                .parse()
                .map_err(|_| "bad font id")?;
            let ver: u64 = parts
                .next()
                .ok_or("bad font spec")?
                .parse()
                .map_err(|_| "bad font ver")?;
            let path = parts.next().ok_or("bad font path")?.to_string();
            (id, ver, path)
        } else if let Some(obj) = item.as_object() {
            let id = obj
                .get("id")
                .or_else(|| obj.get("face_id"))
                .and_then(Value::as_u64)
                .ok_or("font entry missing id")?;
            let ver = obj
                .get("version")
                .or_else(|| obj.get("face_version"))
                .and_then(Value::as_u64)
                .ok_or("font entry missing version")?;
            let path = obj
                .get("path")
                .and_then(Value::as_str)
                .ok_or("font entry missing path")?
                .to_string();
            (id, ver, path)
        } else {
            return Err("invalid register_fonts entry".into());
        };
        let resolved = resolve_rel(base_dir, &path_str);
        let bytes = fs::read(&resolved)
            .map_err(|e| format!("read font {}: {e}", resolved.display()))?;
        player
            .assets
            .register_font_ttf(id, ver, bytes)
            .map_err(|e| e.to_string())?;
    }
    Ok(())
}

fn register_images_json(
    player: &mut WindowedPlayer,
    base_dir: &Path,
    val: Option<&Value>,
) -> Result<(), String> {
    let Some(items) = val.and_then(Value::as_array) else {
        return Ok(());
    };
    for item in items {
        if let Some(spec) = item.as_str() {
            let mut parts = spec.splitn(5, ':');
            let id: u64 = parts
                .next()
                .ok_or("bad image spec")?
                .parse()
                .map_err(|_| "bad image id")?;
            let ver: u64 = parts
                .next()
                .ok_or("bad image spec")?
                .parse()
                .map_err(|_| "bad image ver")?;
            let iw: u16 = parts
                .next()
                .ok_or("bad image w")?
                .parse()
                .map_err(|_| "bad image w")?;
            let ih: u16 = parts
                .next()
                .ok_or("bad image h")?
                .parse()
                .map_err(|_| "bad image h")?;
            let rgba = decode_hex(parts.next().ok_or("bad image hex")?)?;
            player
                .assets
                .register_image_rgba(id, ver, iw, ih, rgba)
                .map_err(|e| e.to_string())?;
        } else if let Some(obj) = item.as_object() {
            let id = obj
                .get("id")
                .or_else(|| obj.get("image_id"))
                .and_then(Value::as_u64)
                .ok_or("image entry missing id")?;
            let ver = obj
                .get("version")
                .or_else(|| obj.get("image_version"))
                .and_then(Value::as_u64)
                .ok_or("image entry missing version")?;
            let iw = obj
                .get("width")
                .and_then(Value::as_u64)
                .and_then(|v| u16::try_from(v).ok())
                .ok_or("image entry missing/invalid width")?;
            let ih = obj
                .get("height")
                .and_then(Value::as_u64)
                .and_then(|v| u16::try_from(v).ok())
                .ok_or("image entry missing/invalid height")?;
            let rgba = if let Some(hex) = obj.get("rgba_hex").and_then(Value::as_str) {
                decode_hex(hex)?
            } else if let Some(p) = obj.get("rgba_path").and_then(Value::as_str) {
                let resolved = resolve_rel(base_dir, p);
                fs::read(&resolved)
                    .map_err(|e| format!("read image {}: {e}", resolved.display()))?
            } else {
                vec![128u8; usize::from(iw) * usize::from(ih) * 4]
            };
            player
                .assets
                .register_image_rgba(id, ver, iw, ih, rgba)
                .map_err(|e| e.to_string())?;
        } else {
            return Err("invalid register_images entry".into());
        }
    }
    Ok(())
}

fn outcome_status(outcome: &ApplyOutcome) -> &'static str {
    match outcome {
        ApplyOutcome::Applied { .. } => "Applied",
        ApplyOutcome::NeedResync { .. } => "NeedResync",
        ApplyOutcome::WaitingForResource { .. } => "WaitingForResource",
        ApplyOutcome::Rejected { .. } => "Rejected",
    }
}

pub fn cmd_check_corpus(args: &[String]) -> Result<Value, String> {
    let manifest_path = PathBuf::from(flag_val(args, "--manifest")?);
    let base_dir = manifest_path.parent().unwrap_or_else(|| Path::new("."));
    let raw = fs::read_to_string(&manifest_path)
        .map_err(|e| format!("read manifest {}: {e}", manifest_path.display()))?;
    let manifest: Value =
        serde_json::from_str(&raw).map_err(|e| format!("parse manifest json: {e}"))?;

    let default_w = manifest
        .get("width")
        .and_then(Value::as_u64)
        .and_then(|v| u16::try_from(v).ok())
        .unwrap_or(640);
    let default_h = manifest
        .get("height")
        .and_then(Value::as_u64)
        .and_then(|v| u16::try_from(v).ok())
        .unwrap_or(480);
    let cases = manifest
        .get("cases")
        .and_then(Value::as_array)
        .ok_or("manifest missing cases array")?;

    let mut player = WindowedPlayer::new(default_w, default_h);
    let mut passed = 0usize;
    let mut mismatches = Vec::new();

    for case in cases {
        let name = case
            .get("name")
            .and_then(Value::as_str)
            .unwrap_or("unnamed")
            .to_string();
        let wosc_str = case
            .get("wosc_path")
            .and_then(Value::as_str)
            .ok_or_else(|| format!("case {name} missing wosc_path"))?;
        let fresh = case
            .get("fresh_player")
            .and_then(Value::as_bool)
            .unwrap_or(false);
        if fresh {
            let cw = case
                .get("width")
                .and_then(Value::as_u64)
                .and_then(|v| u16::try_from(v).ok())
                .unwrap_or(default_w);
            let ch = case
                .get("height")
                .and_then(Value::as_u64)
                .and_then(|v| u16::try_from(v).ok())
                .unwrap_or(default_h);
            player = WindowedPlayer::new(cw, ch);
        }
        register_fonts_json(&mut player, base_dir, case.get("register_fonts"))?;
        register_images_json(&mut player, base_dir, case.get("register_images"))?;

        let wosc_path = resolve_rel(base_dir, wosc_str);
        let bytes = fs::read(&wosc_path)
            .map_err(|e| format!("case {name} read {}: {e}", wosc_path.display()))?;
        let got_status = match decode_wosc_frame(&bytes) {
            Err(_) => "Rejected".to_string(),
            Ok(frame) => match player.apply_frame(&frame) {
                Ok(outcome) => outcome_status(&outcome).to_string(),
                Err(_) => "Fault".to_string(),
            },
        };
        let got_gen = player.presented_generation();
        let got_nodes = player.resident_nodes();

        let exp_status = case
            .get("expected_outcome")
            .and_then(Value::as_str)
            .unwrap_or("");
        let exp_gen = case.get("expected_generation").and_then(Value::as_u64);
        let exp_nodes = case
            .get("expected_resident_nodes")
            .and_then(Value::as_u64)
            .map(|v| v as usize);

        let status_ok = exp_status.is_empty() || got_status == exp_status;
        let gen_ok = exp_gen.is_none_or(|g| got_gen == g);
        let nodes_ok = exp_nodes.is_none_or(|n| got_nodes == n);
        if status_ok && gen_ok && nodes_ok {
            passed += 1;
        } else {
            mismatches.push(json!({
                "name": name,
                "expected_outcome": exp_status,
                "got_outcome": got_status,
                "expected_generation": exp_gen,
                "got_generation": got_gen,
                "expected_resident_nodes": exp_nodes,
                "got_resident_nodes": got_nodes,
            }));
        }
    }

    let ok = mismatches.is_empty();
    Ok(json!({
        "ok": ok,
        "total": cases.len(),
        "passed": passed,
        "mismatches": mismatches,
    }))
}

pub fn cmd_render_sequence(args: &[String]) -> Result<Value, String> {
    let width: u16 = flag_val(args, "--width")?
        .parse()
        .map_err(|_| "invalid --width")?;
    let height: u16 = flag_val(args, "--height")?
        .parse()
        .map_err(|_| "invalid --height")?;
    let frames_arg = flag_val(args, "--frames")?;
    let out_dir = PathBuf::from(flag_val(args, "--out-dir")?);
    fs::create_dir_all(&out_dir).map_err(|e| format!("create out-dir: {e}"))?;

    let mut player = WindowedPlayer::new(width, height);
    for spec in flag_vals(args, "--font") {
        let mut parts = spec.splitn(3, ':');
        let id: u64 = parts
            .next()
            .ok_or("bad --font")?
            .parse()
            .map_err(|_| "bad font id")?;
        let ver: u64 = parts
            .next()
            .ok_or("bad --font")?
            .parse()
            .map_err(|_| "bad font ver")?;
        let path = parts.next().ok_or("bad --font path")?;
        let bytes = fs::read(path).map_err(|e| format!("read font {path}: {e}"))?;
        player
            .assets
            .register_font_ttf(id, ver, bytes)
            .map_err(|e| e.to_string())?;
    }
    for spec in flag_vals(args, "--image") {
        let mut parts = spec.splitn(5, ':');
        let id: u64 = parts
            .next()
            .ok_or("bad --image")?
            .parse()
            .map_err(|_| "bad image id")?;
        let ver: u64 = parts
            .next()
            .ok_or("bad --image")?
            .parse()
            .map_err(|_| "bad image ver")?;
        let iw: u16 = parts
            .next()
            .ok_or("bad --image w")?
            .parse()
            .map_err(|_| "bad image w")?;
        let ih: u16 = parts
            .next()
            .ok_or("bad --image h")?
            .parse()
            .map_err(|_| "bad image h")?;
        let rgba = decode_hex(parts.next().ok_or("bad --image hex")?)?;
        player
            .assets
            .register_image_rgba(id, ver, iw, ih, rgba)
            .map_err(|e| e.to_string())?;
    }

    let _ = flag_opt(args, "--unused");
    let frame_paths: Vec<&str> = frames_arg
        .split(',')
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .collect();
    if frame_paths.is_empty() {
        return Err("--frames must list at least one WOSC file".into());
    }

    let full_roi = PixelRoi {
        x: 0,
        y: 0,
        w: u32::from(width),
        h: u32::from(height),
    };
    let mut reports = Vec::with_capacity(frame_paths.len());
    for (idx, frame_path) in frame_paths.iter().enumerate() {
        let bytes = fs::read(frame_path)
            .map_err(|e| format!("read frame {frame_path}: {e}"))?;
        let outcome = player
            .apply_wosc_bytes(&bytes)
            .map_err(|e| e.to_string())?;
        let status = outcome_status(&outcome);
        let (copied_bytes, redrawn_pixels, visited_nodes, sorted_nodes, gpu_redrawn_pixels) =
            match &outcome {
                ApplyOutcome::Applied {
                    copied_bytes,
                    redrawn_pixels,
                    visited_nodes,
                    sorted_nodes,
                    gpu_redrawn_pixels,
                    ..
                } => (
                    *copied_bytes,
                    *redrawn_pixels,
                    *visited_nodes,
                    *sorted_nodes,
                    *gpu_redrawn_pixels,
                ),
                _ => (0, 0, 0, 0, 0),
            };
        let png_path = out_dir.join(format!("frame-{idx}.png"));
        let png = encode_rgba_png(player.presented_rgba(), width, height)
            .map_err(|e| e.to_string())?;
        fs::write(&png_path, &png).map_err(|e| format!("write {}: {e}", png_path.display()))?;
        let non_white = non_white_pixels(player.presented_rgba(), width, full_roi);
        let (cold, _) = player.render_full_cold().map_err(|e| e.to_string())?;
        let diff = compare_rgba_roi(player.presented_rgba(), &cold, width, height, None)
            .map_err(|e| e.to_string())?;
        let first_diff = if diff.diff_pixels > 0 {
            let mut found = Value::Null;
            let actual = player.presented_rgba();
            let stride = usize::from(width) * 4;
            'outer: for y in 0..usize::from(height) {
                for x in 0..usize::from(width) {
                    let i = y * stride + x * 4;
                    if actual[i..i + 4] != cold[i..i + 4] {
                        found = json!({
                            "x": x,
                            "y": y,
                            "actual": &actual[i..i + 4],
                            "cold": &cold[i..i + 4],
                        });
                        break 'outer;
                    }
                }
            }
            found
        } else {
            Value::Null
        };
        reports.push(json!({
            "index": idx,
            "status": status,
            "generation": player.presented_generation(),
            "resident_nodes": player.resident_nodes(),
            "non_white_pixels": non_white,
            "cold_diff_pixels": diff.diff_pixels,
            "first_cold_diff": first_diff,
            "copied_bytes": copied_bytes,
            "redrawn_pixels": redrawn_pixels,
            "gpu_redrawn_pixels": gpu_redrawn_pixels,
            "visited_nodes": visited_nodes,
            "sorted_nodes": sorted_nodes,
            "png_path": png_path.display().to_string(),
        }));
    }

    Ok(json!({
        "ok": true,
        "frames": reports,
    }))
}
