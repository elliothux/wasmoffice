//! Headless benchmark/probe CLI for P45.3 (`wasmoffice-gpui-host`).
//!
//! Emits a JSON report measuring tile render time, hit accuracy, zoomed caret
//! delta, active tile buffers after release, stale request cancellation, drag
//! command count, and PDF edit -> undo -> save -> reopen core parity.

use std::env;
use std::path::PathBuf;
use std::sync::Arc;

use serde_json::json;
use wasmoffice_gpui_host::viewport::{
    GeometryCaret, GeometryLine, GeometryObject, ObjectTransformSpace, PageGeometryBinding,
    PageGeometryCache, PageGeometryIndex, TableBoundsSpace, ViewportState, ViewportTransform,
};
use wasmoffice_gpui_host::worker::{
    run_pdf_edit_undo_save_reopen_parity, DocumentSource, WorkerHandle,
};
use wasmoffice_host::{Engine, Format, OpenSessionOptions};

struct ProbeArgs {
    input: Option<PathBuf>,
    format: Format,
    scale: f64,
    tile_size: u32,
}

fn parse_args() -> Result<ProbeArgs, String> {
    let mut input: Option<PathBuf> = None;
    let mut format = Format::Pdf;
    let mut scale = 1.0f64;
    let mut tile_size = 256u32;
    let mut iter = env::args().skip(1);
    while let Some(arg) = iter.next() {
        match arg.as_str() {
            "--input" => {
                let path = iter.next().ok_or("--input requires a path")?;
                input = Some(PathBuf::from(path));
            }
            "--format" => {
                let raw = iter.next().ok_or("--format requires a format name")?;
                format = Format::from_str_name(&raw)
                    .ok_or_else(|| format!("unsupported format: {raw}"))?;
            }
            "--scale" => {
                let raw = iter.next().ok_or("--scale requires a number")?;
                scale = raw.parse::<f64>().map_err(|e| format!("bad --scale: {e}"))?;
            }
            "--tile-size" => {
                let raw = iter.next().ok_or("--tile-size requires a positive u32")?;
                tile_size = raw
                    .parse::<u32>()
                    .map_err(|e| format!("bad --tile-size: {e}"))?;
            }
            other => return Err(format!("unknown argument: {other}")),
        }
    }
    Ok(ProbeArgs {
        input,
        format,
        scale,
        tile_size,
    })
}

fn create_synthetic_pdf(engine: &Engine) -> Result<Arc<[u8]>, String> {
    let session = engine
        .open_session(Format::Pdf)
        .map_err(|e| e.to_string())?;
    let budget = session
        .call_json(&json!({ "operation": "defaultPdfBudget" }), &[])
        .map_err(|e| e.to_string())?;
    session
        .call_json(
            &json!({
                "operation": "createPdf",
                "width": 612,
                "height": 792,
                "budget": budget
            }),
            &[],
        )
        .map_err(|e| e.to_string())?;
    let bytes = session.save_bytes(0).map_err(|e| e.to_string())?;
    session.close().map_err(|e| e.to_string())?;
    Ok(Arc::from(bytes.into_boxed_slice()))
}

fn probe_foreground_viewport() -> Result<(bool, f64, u64, u64), String> {
    let binding = PageGeometryBinding {
        document_id: "probe-vp".into(),
        revision: 0,
        layout_id: 1,
        page: 1,
    };
    let angle = std::f64::consts::FRAC_PI_4;
    let (sin_a, cos_a) = angle.sin_cos();
    let index = PageGeometryIndex {
        revision: 0,
        layout_id: 1,
        page: 1,
        width: 612.0,
        height: 792.0,
        objects: vec![GeometryObject {
            id: "obj-rot".into(),
            kind: "shape".into(),
            x: 0.0,
            y: 0.0,
            width: 100.0,
            height: 50.0,
            transform: vec![cos_a, sin_a, -sin_a, cos_a, 200.0, 200.0],
            z_index: 2,
            read_only: false,
        }],
        lines: vec![GeometryLine {
            paragraph: 0,
            line_index: 0,
            x: 50.0,
            y: 80.0,
            width: 100.0,
            height: 16.0,
            vertical: None,
            base_level: 0,
            cell_clip: None,
            read_only_reason: String::new(),
            carets: vec![
                GeometryCaret {
                    offset: 0,
                    x: 50.0,
                    y: 80.0,
                    height: 16.0,
                    affinity: "after".into(),
                    bidi_level: Some(0),
                    frame_start: None,
                },
                GeometryCaret {
                    offset: 1,
                    x: 75.0,
                    y: 80.0,
                    height: 16.0,
                    affinity: "before".into(),
                    bidi_level: Some(0),
                    frame_start: None,
                },
            ],
        }],
        tables: Vec::new(),
    };

    let mut vp = ViewportState::new(ViewportTransform::default());
    vp.geometry = PageGeometryCache::new(
        ObjectTransformSpace::ObjectLocal,
        TableBoundsSpace::TableLocal,
    );
    vp.geometry.set(&binding, index)?;
    let hit_ok = vp
        .geometry
        .hit_test_object(200.0 + 30.0 * cos_a - 20.0 * sin_a, 200.0 + 30.0 * sin_a + 20.0 * cos_a, Some(1), 0.0)
        .map(|o| o.id.as_str())
        == Some("obj-rot");

    vp.pointer_down(75.0, 88.0, 1, 0.0)?;
    let mut max_delta = 0.0f64;
    for (zoom, dpr) in [(0.75, 1.0), (1.0, 1.0), (1.5, 2.0), (2.5, 2.0)] {
        vp.transform.dpr = dpr;
        vp.set_zoom(zoom)?;
        if let Some(rect) = vp.caret_screen_rect()? {
            max_delta = max_delta.max((rect.x - 75.0 * zoom * dpr).abs());
            max_delta = max_delta.max((rect.y - 80.0 * zoom * dpr).abs());
        }
    }

    // Drag gesture probe on rotated object: 20 moves -> 1 commit on pointer release.
    vp.transform.dpr = 1.0;
    vp.set_zoom(1.0)?;
    let ox = 200.0 + 30.0 * cos_a - 20.0 * sin_a;
    let oy = 200.0 + 30.0 * sin_a + 20.0 * cos_a;
    vp.pointer_down(ox, oy, 1, 0.0)?;
    for i in 1..=20 {
        let _ = vp.pointer_move(ox + i as f64, oy + i as f64)?;
    }
    let _cmd = vp.pointer_up();
    let (moves, emits) = vp.drag_stats();
    Ok((hit_ok, max_delta, moves, emits))
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let args = parse_args()?;
    let (hit_ok, zoomed_caret_delta, drag_moves, drag_commits) = probe_foreground_viewport()?;

    let engine = Engine::init()?;
    let source = match &args.input {
        Some(path) => DocumentSource::File {
            document_id: "probe-file".into(),
            format: args.format,
            path: path.clone(),
        },
        None => DocumentSource::Bytes {
            document_id: "probe-synthetic".into(),
            format: Format::Pdf,
            bytes: create_synthetic_pdf(&engine)?,
        },
    };
    let synthetic_pdf = match &source {
        DocumentSource::Bytes { bytes, .. } => Some(Arc::clone(bytes)),
        DocumentSource::File { .. } => None,
    };

    let worker = WorkerHandle::spawn(engine);
    let tracker = worker.tracker();
    worker.open(source, OpenSessionOptions::default())?;

    // Trigger stale cancellation by issuing 2 rapid requests.
    let (_id1, _c1, rx1) = worker.render_page_tiles(1, (args.scale * 0.5).max(0.25), args.tile_size)?;
    let (_id2, _c2, rx2) = worker.render_page_tiles(1, args.scale, args.tile_size)?;
    let _ = rx1.recv()??;
    let batch = rx2.recv()??.ok_or("latest tile batch unexpectedly cancelled")?;
    let render_time_ms = batch.render_time_us as f64 / 1000.0;
    let tile_count = batch.tiles.len();
    let live_before_release = tracker.live_buffers();
    let bytes_before_release = tracker.live_bytes();

    drop(batch);
    let live_after_release = tracker.live_buffers();
    let bytes_after_release = tracker.live_bytes();
    let stale_cancelled = worker.gate().cancelled_count();

    let parity_ok = match synthetic_pdf {
        Some(pdf) => Some(run_pdf_edit_undo_save_reopen_parity(&worker, pdf)?),
        None => None,
    };
    worker.shutdown();

    let report = json!({
        "prototype": "p45.3-gpui-host",
        "environment": {
            "os": env::consts::OS,
            "arch": env::consts::ARCH,
            "displayBackend": "headless-software-tiny-skia",
            "gpuAttached": false,
            "hz120Verified": false
        },
        "tileRenderMs": render_time_ms,
        "tileCount": tile_count,
        "hitAccuracy": hit_ok,
        "zoomedCaretDeltaPx": zoomed_caret_delta,
        "dragMoveEvents": drag_moves,
        "dragReleaseCommands": drag_commits,
        "activeTileBuffersBeforeRelease": live_before_release,
        "activeTileBytesBeforeRelease": bytes_before_release,
        "activeTileBuffersAfterRelease": live_after_release,
        "activeTileBytesAfterRelease": bytes_after_release,
        "staleCancelledCount": stale_cancelled,
        "editUndoSaveReopenParity": parity_ok
    });
    println!("{}", serde_json::to_string_pretty(&report)?);
    Ok(())
}
