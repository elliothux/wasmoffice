//! Native CLI for `wasmoffice-raster`: WOSC v2 rendering, 26-opcode verification, G06 atomicity,
//! and ROI PNG comparison. Prints structured JSON to stdout and exits non-zero on failure.

use std::fs;
use std::path::PathBuf;
use std::process::ExitCode;

mod cli_extra;

use serde_json::{Value, json};
#[cfg(feature = "test-hooks")]
use vello_common::kurbo::BezPath;
use wasmoffice_raster::*;

fn main() -> ExitCode {
    match run() {
        Ok(val) => {
            println!("{}", serde_json::to_string_pretty(&val).unwrap());
            if val.get("ok").and_then(Value::as_bool) == Some(false) {
                ExitCode::FAILURE
            } else {
                ExitCode::SUCCESS
            }
        }
        Err(msg) => {
            eprintln!("{}", json!({ "ok": false, "error": msg }));
            ExitCode::FAILURE
        }
    }
}

fn run() -> Result<Value, String> {
    let args: Vec<String> = std::env::args().collect();
    let sub = args.get(1).map(String::as_str).unwrap_or("");
    match sub {
        "render-wosc" => cmd_render_wosc(&args[2..]),
        #[cfg(feature = "test-hooks")]
        "verify-26-ops" => cmd_verify_26_ops(&args[2..]),
        #[cfg(not(feature = "test-hooks"))]
        "verify-26-ops" => Err(
            "verify-26-ops requires building wasmoffice-raster with --features test-hooks".into(),
        ),
        #[cfg(feature = "test-hooks")]
        "verify-g06-atomic" => cmd_verify_g06_atomic(),
        #[cfg(not(feature = "test-hooks"))]
        "verify-g06-atomic" => Err(
            "verify-g06-atomic requires building wasmoffice-raster with --features test-hooks"
                .into(),
        ),
        "compare-png" => cmd_compare_png(&args[2..]),
        "check-corpus" => cli_extra::cmd_check_corpus(&args[2..]),
        "render-sequence" => cli_extra::cmd_render_sequence(&args[2..]),
        _ => Err(
            "usage: wasmoffice-raster-cli <render-wosc|verify-26-ops|verify-g06-atomic|compare-png|check-corpus|render-sequence> [args]"
                .into(),
        ),
    }
}

fn flag_val<'a>(args: &'a [String], name: &str) -> Result<&'a str, String> {
    let mut i = 0;
    while i < args.len() {
        if args[i] == name {
            return args
                .get(i + 1)
                .map(String::as_str)
                .ok_or_else(|| format!("missing value for {name}"));
        }
        i += 1;
    }
    Err(format!("missing required flag {name}"))
}

fn flag_vals<'a>(args: &'a [String], name: &str) -> Vec<&'a str> {
    let mut out = Vec::new();
    let mut i = 0;
    while i + 1 < args.len() {
        if args[i] == name {
            out.push(args[i + 1].as_str());
            i += 2;
        } else {
            i += 1;
        }
    }
    out
}

fn flag_opt<'a>(args: &'a [String], name: &str) -> Option<&'a str> {
    flag_vals(args, name).into_iter().next()
}

fn decode_hex(s: &str) -> Result<Vec<u8>, String> {
    let s = s.trim();
    if !s.len().is_multiple_of(2) {
        return Err("rgba_hex length must be even".into());
    }
    let mut out = Vec::with_capacity(s.len() / 2);
    let bytes = s.as_bytes();
    for pair in bytes.as_chunks::<2>().0 {
        let h = std::str::from_utf8(pair).map_err(|_| "invalid hex utf8")?;
        let v = u8::from_str_radix(h, 16).map_err(|_| format!("invalid hex byte: {h}"))?;
        out.push(v);
    }
    Ok(out)
}

fn cmd_render_wosc(args: &[String]) -> Result<Value, String> {
    let in_path = PathBuf::from(flag_val(args, "--in")?);
    let out_path = PathBuf::from(flag_val(args, "--out")?);
    let width: u16 = flag_val(args, "--width")?
        .parse()
        .map_err(|_| "invalid --width")?;
    let height: u16 = flag_val(args, "--height")?
        .parse()
        .map_err(|_| "invalid --height")?;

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

    let wosc_bytes = fs::read(&in_path).map_err(|e| format!("read wosc: {e}"))?;
    let outcome = player
        .apply_wosc_bytes(&wosc_bytes)
        .map_err(|e| e.to_string())?;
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
        } => {
            let png = encode_rgba_png(player.presented_rgba(), width, height)
                .map_err(|e| e.to_string())?;
            if let Some(parent) = out_path.parent()
                && !parent.as_os_str().is_empty()
            {
                fs::create_dir_all(parent).map_err(|e| e.to_string())?;
            }
            fs::write(&out_path, &png).map_err(|e| format!("write png: {e}"))?;
            let sha256 = sha256_hex(player.presented_rgba());
            Ok(json!({
                "ok": true,
                "presented_generation": generation,
                "doc_version": doc_version,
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
                "sha256": sha256,
                "out": out_path.display().to_string(),
            }))
        }
        other => Err(format!("frame did not apply: {other:?}")),
    }
}

#[cfg(feature = "test-hooks")]
fn node(id: u64, region_id: u64, z_order: i32, bounds: Rect, op: DrawOp) -> DrawNode {
    DrawNode {
        id,
        region_id,
        spatial_id: 0,
        clip_id: 0,
        style_id: 0,
        z_order,
        bounds,
        resource_refs: Vec::new(),
        op,
    }
}

#[cfg(feature = "test-hooks")]
fn register_cli_assets(assets: &mut AssetStore) -> Result<(), String> {
    // Bold 'H'-like vector glyph outline in 1000 UPM design space (Y-up).
    let mut bp = BezPath::new();
    bp.move_to((50.0, 0.0));
    bp.line_to((200.0, 0.0));
    bp.line_to((200.0, 300.0));
    bp.line_to((500.0, 300.0));
    bp.line_to((500.0, 0.0));
    bp.line_to((650.0, 0.0));
    bp.line_to((650.0, 700.0));
    bp.line_to((500.0, 700.0));
    bp.line_to((500.0, 420.0));
    bp.line_to((200.0, 420.0));
    bp.line_to((200.0, 700.0));
    bp.line_to((50.0, 700.0));
    bp.close_path();
    assets
        .register_glyph_outline(
            DesignOutlineKey {
                face_id: 1,
                face_version: 1,
                glyph_id: 1,
                var_coords_hash: 0,
            },
            bp,
            1000,
        )
        .expect("register test glyph outline");

    // 4x4 checkerboard RGBA8 image (id=10, ver=1).
    let mut img = Vec::with_capacity(4 * 4 * 4);
    for y in 0..4 {
        for x in 0..4 {
            let c = if (x + y) % 2 == 0 {
                [30, 120, 220, 255]
            } else {
                [240, 200, 40, 255]
            };
            img.extend_from_slice(&c);
        }
    }
    assets
        .register_image_rgba(10, 1, 4, 4, img)
        .map_err(|e| e.to_string())?;
    Ok(())
}

fn non_white_pixels(rgba: &[u8], w: u16, roi: PixelRoi) -> u64 {
    let mut count = 0u64;
    let stride = usize::from(w) * 4;
    for y in roi.y..roi.y + roi.h {
        let row = y as usize * stride;
        for x in roi.x..roi.x + roi.w {
            let i = row + x as usize * 4;
            if rgba[i] != 255 || rgba[i + 1] != 255 || rgba[i + 2] != 255 {
                count += 1;
            }
        }
    }
    count
}

#[cfg(feature = "test-hooks")]
fn cmd_verify_26_ops(args: &[String]) -> Result<Value, String> {
    let out_dir = PathBuf::from(flag_val(args, "--out-dir")?);
    fs::create_dir_all(&out_dir).map_err(|e| format!("create out-dir: {e}"))?;

    let w = 640u16;
    let h = 480u16;
    let mut player = WindowedPlayer::new(w, h);
    register_cli_assets(&mut player.assets)?;

    let mut ops = Vec::new();
    let mut roi_checks: Vec<(u8, &'static str, PixelRoi)> = Vec::new();
    let mut next_id = 1u64;
    let mut z = 1i32;
    let mut push = |bounds: Rect, op: DrawOp, name: Option<(&'static str, PixelRoi)>| {
        let code = op.opcode();
        ops.push(SceneDeltaOp::InsertNode(node(next_id, 1, z, bounds, op)));
        if let Some((n, r)) = name {
            roi_checks.push((code, n, r));
        }
        next_id += 1;
        z += 1;
    };

    // 0 FillRect
    push(
        Rect::new(10.0, 10.0, 50.0, 40.0),
        DrawOp::FillRect {
            rect: Rect::new(10.0, 10.0, 50.0, 40.0),
            color: Rgba8::new(220, 60, 60, 255),
        },
        Some(("FillRect", PixelRoi { x: 10, y: 10, w: 50, h: 40 })),
    );
    // 1 GradientRect with exact half-plane clip
    push(
        Rect::new(70.0, 10.0, 70.0, 40.0),
        DrawOp::GradientRect {
            rect: Rect::new(70.0, 10.0, 70.0, 40.0),
            x0: 80.0,
            y0: 10.0,
            x1: 125.0,
            y1: 50.0,
            has_clip_halfplane: true,
            stops: vec![
                GradientStop { offset: 0.0, color: Rgba8::new(20, 80, 220, 255) },
                GradientStop { offset: 1.0, color: Rgba8::new(40, 200, 160, 255) },
            ],
        },
        Some(("GradientRect", PixelRoi { x: 70, y: 10, w: 70, h: 40 })),
    );
    // 2 RadialGradientRect
    push(
        Rect::new(150.0, 10.0, 60.0, 40.0),
        DrawOp::RadialGradientRect {
            rect: Rect::new(150.0, 10.0, 60.0, 40.0),
            cx0: 180.0,
            cy0: 30.0,
            r0: 2.0,
            cx1: 180.0,
            cy1: 30.0,
            r1: 28.0,
            stops: vec![
                GradientStop { offset: 0.0, color: Rgba8::new(255, 200, 0, 255) },
                GradientStop { offset: 1.0, color: Rgba8::new(120, 20, 180, 255) },
            ],
        },
        Some(("RadialGradientRect", PixelRoi { x: 150, y: 10, w: 60, h: 40 })),
    );
    // 3 PatternRect
    push(
        Rect::new(220.0, 10.0, 60.0, 40.0),
        DrawOp::PatternRect {
            rect: Rect::new(220.0, 10.0, 60.0, 40.0),
            img_id: 10,
            img_ver: 1,
            tile_w: 16.0,
            tile_h: 16.0,
            sample_mode: SampleMode::Nearest,
        },
        Some(("PatternRect", PixelRoi { x: 220, y: 10, w: 60, h: 40 })),
    );
    // 4 StrokeRect (1px hairline integer snap)
    push(
        Rect::new(290.0, 10.0, 60.0, 40.0),
        DrawOp::StrokeRect {
            rect: Rect::new(290.0, 10.0, 60.0, 40.0),
            stroke_w: 1.0,
            color: Rgba8::new(10, 10, 10, 255),
            raster_mode: RasterMode::Integer,
        },
        Some(("StrokeRect", PixelRoi { x: 288, y: 8, w: 64, h: 44 })),
    );
    // 5 Glyphs (including seam crossing x=255.6 with floor() snap)
    push(
        Rect::new(240.0, 70.0, 60.0, 40.0),
        DrawOp::Glyphs {
            face_id: 1,
            face_ver: 1,
            font_size: 28.0,
            color: Rgba8::new(20, 20, 20, 255),
            integer_snap: true,
            glyphs: vec![
                GlyphPos { glyph_id: 1, x: 255.6, y: 100.0 },
                GlyphPos { glyph_id: 1, x: 274.2, y: 100.0 },
            ],
        },
        Some(("Glyphs", PixelRoi { x: 250, y: 72, w: 50, h: 32 })),
    );
    // 6 Image
    push(
        Rect::new(10.0, 70.0, 48.0, 48.0),
        DrawOp::Image {
            rect: Rect::new(10.0, 70.0, 48.0, 48.0),
            img_id: 10,
            img_ver: 1,
            sample_mode: SampleMode::Linear,
        },
        Some(("Image", PixelRoi { x: 10, y: 70, w: 48, h: 48 })),
    );
    // 7 Path (filled even-odd diamond)
    push(
        Rect::new(70.0, 70.0, 50.0, 48.0),
        DrawOp::Path {
            is_stroke: false,
            even_odd: true,
            stroke_w: 1.0,
            color: Rgba8::new(30, 150, 70, 255),
            segs: vec![
                PathSeg::Move { x: 95.0, y: 70.0 },
                PathSeg::Line { x: 120.0, y: 94.0 },
                PathSeg::Line { x: 95.0, y: 118.0 },
                PathSeg::Line { x: 70.0, y: 94.0 },
                PathSeg::Close,
            ],
        },
        Some(("Path", PixelRoi { x: 70, y: 70, w: 50, h: 48 })),
    );
    // 8 Transform + 10 Style + 11 PixelCenters + 12 IntegerScreenGlyphs + 9 ClipRect + 13 Restore
    push(Rect::new(0.0, 0.0, 0.0, 0.0), DrawOp::Transform(Mat2D::translate(370.0, 10.0)), None);
    push(
        Rect::new(0.0, 0.0, 0.0, 0.0),
        DrawOp::Style {
            fill_alpha: 0.7,
            stroke_alpha: 1.0,
            blend_mode: BlendMode::Multiply,
        },
        None,
    );
    push(Rect::new(0.0, 0.0, 0.0, 0.0), DrawOp::PixelCenters(true), None);
    push(Rect::new(0.0, 0.0, 0.0, 0.0), DrawOp::IntegerScreenGlyphs(true), None);
    push(Rect::new(0.0, 0.0, 40.0, 40.0), DrawOp::ClipRect(Rect::new(0.0, 0.0, 40.0, 40.0)), None);
    push(
        Rect::new(0.0, 0.0, 60.0, 40.0),
        DrawOp::FillRect {
            rect: Rect::new(0.0, 0.0, 60.0, 40.0),
            color: Rgba8::new(200, 90, 20, 255),
        },
        Some(("TransformClipStyle", PixelRoi { x: 370, y: 10, w: 40, h: 40 })),
    );
    push(Rect::new(0.0, 0.0, 0.0, 0.0), DrawOp::Restore, None); // pop ClipRect
    push(Rect::new(0.0, 0.0, 0.0, 0.0), DrawOp::Restore, None); // pop Transform

    // 15 ClipPath + Fill + Restore
    push(
        Rect::new(430.0, 10.0, 50.0, 40.0),
        DrawOp::ClipPath {
            even_odd: false,
            segs: vec![
                PathSeg::Move { x: 430.0, y: 50.0 },
                PathSeg::Line { x: 455.0, y: 10.0 },
                PathSeg::Line { x: 480.0, y: 50.0 },
                PathSeg::Close,
            ],
        },
        None,
    );
    push(
        Rect::new(430.0, 10.0, 50.0, 40.0),
        DrawOp::FillRect {
            rect: Rect::new(430.0, 10.0, 50.0, 40.0),
            color: Rgba8::new(150, 40, 210, 255),
        },
        Some(("ClipPath", PixelRoi { x: 430, y: 10, w: 50, h: 40 })),
    );
    push(Rect::new(0.0, 0.0, 0.0, 0.0), DrawOp::Restore, None);

    // 16 Nested Layer with opacity + blend
    push(
        Rect::new(490.0, 10.0, 60.0, 40.0),
        DrawOp::Layer {
            opacity: 0.6,
            blend_mode: BlendMode::Multiply,
            clip_bounds: Rect::new(490.0, 10.0, 60.0, 40.0),
        },
        None,
    );
    push(
        Rect::new(490.0, 10.0, 60.0, 40.0),
        DrawOp::FillRect {
            rect: Rect::new(490.0, 10.0, 60.0, 40.0),
            color: Rgba8::new(20, 140, 210, 255),
        },
        Some(("Layer", PixelRoi { x: 490, y: 10, w: 60, h: 40 })),
    );
    push(Rect::new(0.0, 0.0, 0.0, 0.0), DrawOp::Restore, None);

    // 17 Mask (Alpha)
    push(
        Rect::new(10.0, 140.0, 80.0, 60.0),
        DrawOp::Mask {
            mask_kind: MaskKind::Alpha,
            mask_bounds: Rect::new(10.0, 140.0, 80.0, 60.0),
            prims: vec![MaskPrim::Rect {
                rect: Rect::new(20.0, 150.0, 60.0, 40.0),
                color: Rgba8::new(0, 0, 0, 180),
            }],
        },
        None,
    );
    push(
        Rect::new(10.0, 140.0, 80.0, 60.0),
        DrawOp::FillRect {
            rect: Rect::new(10.0, 140.0, 80.0, 60.0),
            color: Rgba8::new(230, 50, 100, 255),
        },
        Some(("MaskAlpha", PixelRoi { x: 20, y: 150, w: 60, h: 40 })),
    );
    push(Rect::new(0.0, 0.0, 0.0, 0.0), DrawOp::Restore, None);

    // 17 Mask (Luminosity Rec.601)
    push(
        Rect::new(110.0, 140.0, 80.0, 60.0),
        DrawOp::Mask {
            mask_kind: MaskKind::Luminosity,
            mask_bounds: Rect::new(110.0, 140.0, 80.0, 60.0),
            prims: vec![MaskPrim::Rect {
                rect: Rect::new(120.0, 150.0, 60.0, 40.0),
                color: Rgba8::new(0, 255, 0, 255),
            }],
        },
        None,
    );
    push(
        Rect::new(110.0, 140.0, 80.0, 60.0),
        DrawOp::FillRect {
            rect: Rect::new(110.0, 140.0, 80.0, 60.0),
            color: Rgba8::new(20, 90, 240, 255),
        },
        Some(("MaskLuma", PixelRoi { x: 120, y: 150, w: 60, h: 40 })),
    );
    push(Rect::new(0.0, 0.0, 0.0, 0.0), DrawOp::Restore, None);

    // 18 Tile
    push(
        Rect::new(210.0, 140.0, 60.0, 40.0),
        DrawOp::Tile {
            tile_id: 1,
            rect: Rect::new(210.0, 140.0, 15.0, 15.0),
            rx: 3,
            ry: 2,
            color: Rgba8::new(40, 170, 180, 255),
        },
        Some(("Tile", PixelRoi { x: 210, y: 140, w: 45, h: 30 })),
    );
    // 19 ChartTile
    push(
        Rect::new(290.0, 140.0, 80.0, 60.0),
        DrawOp::ChartTile {
            chart_id: 1,
            rect: Rect::new(290.0, 140.0, 80.0, 60.0),
            bars: vec![
                ChartBar { rect: Rect::new(300.0, 170.0, 15.0, 28.0), color: Rgba8::new(40, 110, 230, 255) },
                ChartBar { rect: Rect::new(325.0, 155.0, 15.0, 43.0), color: Rgba8::new(230, 120, 40, 255) },
            ],
        },
        Some(("ChartTile", PixelRoi { x: 290, y: 140, w: 80, h: 60 })),
    );
    // 20 OutlinedPath
    push(
        Rect::new(390.0, 140.0, 60.0, 50.0),
        DrawOp::OutlinedPath {
            stroke_w: 3.0,
            fill: Rgba8::new(250, 210, 60, 255),
            stroke: Rgba8::new(30, 30, 30, 255),
            even_odd: false,
            segs: vec![
                PathSeg::Move { x: 395.0, y: 145.0 },
                PathSeg::Line { x: 445.0, y: 145.0 },
                PathSeg::Line { x: 420.0, y: 185.0 },
                PathSeg::Close,
            ],
        },
        Some(("OutlinedPath", PixelRoi { x: 390, y: 140, w: 60, h: 50 })),
    );
    // 21 DashedPath
    push(
        Rect::new(470.0, 140.0, 80.0, 30.0),
        DrawOp::DashedPath {
            stroke_w: 3.0,
            color: Rgba8::new(200, 30, 30, 255),
            dash_offset: 0.0,
            dashes: vec![8.0, 4.0],
            segs: vec![
                PathSeg::Move { x: 470.0, y: 155.0 },
                PathSeg::Line { x: 550.0, y: 155.0 },
            ],
        },
        Some(("DashedPath", PixelRoi { x: 470, y: 148, w: 80, h: 14 })),
    );
    // 22 RectangleDashedPath
    push(
        Rect::new(10.0, 230.0, 80.0, 50.0),
        DrawOp::RectangleDashedPath {
            rect: Rect::new(10.0, 230.0, 80.0, 50.0),
            stroke_w: 2.0,
            color: Rgba8::new(30, 60, 190, 255),
            dash_offset: 1.0,
            dashes: vec![6.0, 3.0],
        },
        Some(("RectangleDashedPath", PixelRoi { x: 8, y: 228, w: 84, h: 54 })),
    );
    // 23 TextRule
    push(
        Rect::new(110.0, 240.0, 100.0, 6.0),
        DrawOp::TextRule {
            x0: 110.0,
            y0: 242.4,
            x1: 210.0,
            y1: 242.4,
            thickness: 1.0,
            color: Rgba8::new(20, 20, 20, 255),
            integer_snap: true,
        },
        Some(("TextRule", PixelRoi { x: 110, y: 240, w: 100, h: 6 })),
    );
    // 24 ImageRow
    push(
        Rect::new(230.0, 230.0, 110.0, 32.0),
        DrawOp::ImageRow {
            x: 230.0,
            y: 230.0,
            item_w: 28.0,
            item_h: 28.0,
            gap: 8.0,
            images: vec![(10, 1), (10, 1), (10, 1)],
        },
        Some(("ImageRow", PixelRoi { x: 230, y: 230, w: 100, h: 28 })),
    );
    // 25 ImageFrame
    push(
        Rect::new(360.0, 230.0, 60.0, 50.0),
        DrawOp::ImageFrame {
            x: 360.0,
            y: 230.0,
            w: 60.0,
            h: 50.0,
            border_w: 3.0,
            border_rgba: Rgba8::new(25, 25, 25, 255),
            img_id: 10,
            img_ver: 1,
            sample_mode: SampleMode::Nearest,
        },
        Some(("ImageFrame", PixelRoi { x: 360, y: 230, w: 60, h: 50 })),
    );
    // 26 BitmapGlyph
    push(
        Rect::new(440.0, 230.0, 32.0, 32.0),
        DrawOp::BitmapGlyph {
            rect: Rect::new(440.0, 230.0, 32.0, 32.0),
            img_id: 10,
            img_ver: 1,
            color: Rgba8::new(190, 40, 120, 255),
            integer_snap: true,
        },
        Some(("BitmapGlyph", PixelRoi { x: 440, y: 230, w: 32, h: 32 })),
    );

    let reset = SceneFrame::Reset {
        generation: 1,
        doc_version: 1,
        required_resources: vec![ResourceRef::image(10, 1)],
        ops,
    };
    let wire = encode_wosc_frame(&reset).map_err(|e| e.to_string())?;
    let res1 = player.apply_wosc_bytes(&wire).map_err(|e| e.to_string())?;
    let (peak_mask_bytes, peak_alloc_bytes) = match res1 {
        ApplyOutcome::Applied {
            peak_mask_bytes,
            peak_alloc_bytes,
            ..
        } => (peak_mask_bytes, peak_alloc_bytes),
        other => return Err(format!("reset failed: {other:?}")),
    };

    // Incremental delta update on a single corner tile.
    let delta = SceneFrame::Delta {
        base_generation: 1,
        target_generation: 2,
        doc_version: 2,
        required_resources: vec![],
        ops: vec![SceneDeltaOp::InsertNode(node(
            999,
            2,
            500,
            Rect::new(560.0, 400.0, 50.0, 50.0),
            DrawOp::FillRect {
                rect: Rect::new(560.0, 400.0, 50.0, 50.0),
                color: Rgba8::new(15, 180, 90, 255),
            },
        ))],
    };
    let delta_wire = encode_wosc_frame(&delta).map_err(|e| e.to_string())?;
    let _ = player
        .apply_wosc_bytes(&delta_wire)
        .map_err(|e| e.to_string())?;

    let (full_rgba, _fm) = player.render_full_cold().map_err(|e| e.to_string())?;
    let inc_vs_full = compare_rgba_roi(player.presented_rgba(), &full_rgba, w, h, None)
        .map_err(|e| e.to_string())?;
    if inc_vs_full.diff_pixels != 0 {
        return Err(format!(
            "incremental vs full mismatch: diff_pixels={}",
            inc_vs_full.diff_pixels
        ));
    }

    let mut roi_report = Vec::new();
    for (code, name, roi) in roi_checks {
        let covered = non_white_pixels(player.presented_rgba(), w, roi);
        if covered == 0 {
            return Err(format!("opcode {code} ({name}) produced empty ROI"));
        }
        roi_report.push(json!({ "opcode": code, "name": name, "covered_pixels": covered }));
    }

    let inc_png = encode_rgba_png(player.presented_rgba(), w, h).map_err(|e| e.to_string())?;
    let full_png = encode_rgba_png(&full_rgba, w, h).map_err(|e| e.to_string())?;
    fs::write(out_dir.join("scene_26_ops.png"), &inc_png).map_err(|e| e.to_string())?;
    fs::write(out_dir.join("scene_26_ops_full.png"), &full_png).map_err(|e| e.to_string())?;

    Ok(json!({
        "ok": true,
        "opcodes_verified": 26,
        "incremental_vs_full_diff_pixels": inc_vs_full.diff_pixels,
        "peak_mask_bytes": peak_mask_bytes,
        "peak_alloc_bytes": peak_alloc_bytes,
        "rois": roi_report,
    }))
}

#[cfg(feature = "test-hooks")]
fn cmd_verify_g06_atomic() -> Result<Value, String> {
    let w = 512u16;
    let h = 256u16;
    let mut player = WindowedPlayer::new(w, h);
    let init = SceneFrame::Reset {
        generation: 1,
        doc_version: 1,
        required_resources: vec![],
        ops: vec![
            SceneDeltaOp::InsertNode(node(
                1,
                0,
                1,
                Rect::new(20.0, 20.0, 80.0, 80.0),
                DrawOp::FillRect {
                    rect: Rect::new(20.0, 20.0, 80.0, 80.0),
                    color: Rgba8::new(220, 40, 40, 255),
                },
            )),
            SceneDeltaOp::InsertNode(node(
                2,
                1,
                2,
                Rect::new(300.0, 20.0, 80.0, 80.0),
                DrawOp::FillRect {
                    rect: Rect::new(300.0, 20.0, 80.0, 80.0),
                    color: Rgba8::new(40, 90, 220, 255),
                },
            )),
        ],
    };
    let wire1 = encode_wosc_frame(&init).map_err(|e| e.to_string())?;
    player
        .apply_wosc_bytes(&wire1)
        .map_err(|e| e.to_string())?;
    let before_rgba = player.presented_rgba().to_vec();
    let before_gen = player.presented_generation();

    // Region 0 deletes rect, Region 1 adds a valid path while fault hook triggers on region 1.
    let delta = SceneFrame::Delta {
        base_generation: 1,
        target_generation: 2,
        doc_version: 2,
        required_resources: vec![],
        ops: vec![
            SceneDeltaOp::RemoveNode(1),
            SceneDeltaOp::InsertNode(node(
                3,
                1,
                3,
                Rect::new(310.0, 30.0, 60.0, 60.0),
                DrawOp::Path {
                    is_stroke: false,
                    even_odd: false,
                    stroke_w: 1.0,
                    color: Rgba8::new(30, 180, 70, 255),
                    segs: vec![
                        PathSeg::Move { x: 310.0, y: 30.0 },
                        PathSeg::Line { x: 370.0, y: 30.0 },
                        PathSeg::Line { x: 340.0, y: 90.0 },
                        PathSeg::Close,
                    ],
                },
            )),
        ],
    };
    let wire2 = encode_wosc_frame(&delta).map_err(|e| e.to_string())?;

    player.fault_hook = FaultHook::FailOnRegionDraw(1);
    let faulted = player.apply_wosc_bytes(&wire2).is_err();
    if !faulted {
        return Err("expected injected fault on region 1".into());
    }
    let unchanged_pixels = player.presented_rgba() == before_rgba.as_slice();
    let unchanged_gen = player.presented_generation() == before_gen;
    if !unchanged_pixels || !unchanged_gen {
        return Err("G06 violated: state mutated on failed commit".into());
    }

    // Clear fault and retry -> 0px diff vs cold full redraw.
    player.fault_hook = FaultHook::None;
    let _ = player
        .apply_wosc_bytes(&wire2)
        .map_err(|e| e.to_string())?;
    let (cold, _) = player.render_full_cold().map_err(|e| e.to_string())?;
    let retry_diff = compare_rgba_roi(player.presented_rgba(), &cold, w, h, None)
        .map_err(|e| e.to_string())?;
    if retry_diff.diff_pixels != 0 {
        return Err(format!(
            "G06 retry mismatch vs cold redraw: {}",
            retry_diff.diff_pixels
        ));
    }

    // WaitingForResource check (no silent skip).
    let missing_frame = SceneFrame::Delta {
        base_generation: 2,
        target_generation: 3,
        doc_version: 3,
        required_resources: vec![],
        ops: vec![SceneDeltaOp::InsertNode(node(
            4,
            0,
            4,
            Rect::new(10.0, 10.0, 20.0, 20.0),
            DrawOp::Image {
                rect: Rect::new(10.0, 10.0, 20.0, 20.0),
                img_id: 999,
                img_ver: 1,
                sample_mode: SampleMode::Auto,
            },
        ))],
    };
    let missing_res = player
        .apply_wosc_bytes(&encode_wosc_frame(&missing_frame).map_err(|e| e.to_string())?)
        .map_err(|e| e.to_string())?;
    let waiting_ok = matches!(missing_res, ApplyOutcome::WaitingForResource { .. });

    // Corrupt CRC32 rejection.
    let mut bad_crc = wire2.clone();
    bad_crc[40] ^= 0xFF;
    let bad_crc_rejected = matches!(decode_wosc_frame(&bad_crc), Err(RasterError::InvalidCrc { .. }));

    // Illegal opcode 14 rejection.
    let mut bad_op = encode_wosc_frame(&SceneFrame::Reset {
        generation: 1,
        doc_version: 1,
        required_resources: vec![],
        ops: vec![SceneDeltaOp::InsertNode(node(
            1,
            0,
            0,
            Rect::new(0.0, 0.0, 1.0, 1.0),
            DrawOp::Restore,
        ))],
    })
    .map_err(|e| e.to_string())?;
    let last = bad_op.len() - 1;
    bad_op[last] = 14;
    let new_crc = crc32_ieee(&bad_op[WOSC_HEADER_LEN..]);
    bad_op[40..44].copy_from_slice(&new_crc.to_le_bytes());
    let bad_op_rejected = matches!(decode_wosc_frame(&bad_op), Err(RasterError::InvalidOpcode(14)));

    if !waiting_ok || !bad_crc_rejected || !bad_op_rejected {
        return Err("guard check failed in verify-g06-atomic".into());
    }

    Ok(json!({
        "ok": true,
        "fault_rejected": faulted,
        "pixels_unchanged_on_fault": unchanged_pixels,
        "generation_unchanged_on_fault": unchanged_gen,
        "retry_vs_cold_diff_pixels": retry_diff.diff_pixels,
        "waiting_for_resource_ok": waiting_ok,
        "bad_crc_rejected": bad_crc_rejected,
        "bad_opcode_14_rejected": bad_op_rejected,
    }))
}

fn cmd_compare_png(args: &[String]) -> Result<Value, String> {
    let actual_path = flag_val(args, "--actual")?;
    let expected_path = flag_val(args, "--expected")?;
    let a_bytes = fs::read(actual_path).map_err(|e| format!("read actual: {e}"))?;
    let b_bytes = fs::read(expected_path).map_err(|e| format!("read expected: {e}"))?;
    let (aw, ah, a_rgba) = decode_png_rgba(&a_bytes).map_err(|e| e.to_string())?;
    let (bw, bh, b_rgba) = decode_png_rgba(&b_bytes).map_err(|e| e.to_string())?;
    if aw != bw || ah != bh {
        return Err(format!("PNG dimensions differ: {aw}x{ah} vs {bw}x{bh}"));
    }
    let roi = if let Some(s) = flag_opt(args, "--roi") {
        let nums: Vec<u32> = s
            .split(',')
            .map(|p| p.parse::<u32>().map_err(|_| format!("bad roi value: {p}")))
            .collect::<Result<Vec<_>, _>>()?;
        if nums.len() != 4 {
            return Err("--roi expects x,y,w,h".into());
        }
        Some(PixelRoi {
            x: nums[0],
            y: nums[1],
            w: nums[2],
            h: nums[3],
        })
    } else {
        None
    };
    let diff = compare_rgba_roi(&a_rgba, &b_rgba, aw, ah, roi).map_err(|e| e.to_string())?;
    Ok(json!({
        "ok": true,
        "width": aw,
        "height": ah,
        "total_pixels": diff.total_pixels,
        "diff_pixels": diff.diff_pixels,
        "max_channel_diff": diff.max_channel_diff,
        "mae": diff.mae,
        "rmse": diff.rmse,
        "changed_ratio": diff.changed_ratio,
    }))
}
