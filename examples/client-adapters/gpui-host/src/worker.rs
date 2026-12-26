//! Background worker thread owning `wasmoffice_host::Session`, range reading,
//! and `wasmoffice_raster::SceneCache`.
//!
//! Emits immutable `Arc<TileBuffer>` RGBA tile batches to the foreground UI
//! thread and cancels superseded requests before allocating pixel buffers.

use std::collections::BTreeMap;
use std::path::PathBuf;
use std::sync::mpsc::{self, Receiver, Sender};
use std::sync::Arc;
use std::thread::{self, JoinHandle};
use std::time::Instant;

use serde_json::{json, Value};
use wasmoffice_host::{
    BytesRangeReader, CancelToken, Engine, FileRangeReader, Format, HostError, OpenSessionOptions,
    RangeReader, RenderSceneRequest, RenderTargetSpec, Session,
};
use wasmoffice_raster::{
    plan_render_tiles, CacheKey, ExecuteOptions, RenderBackground, RenderBudgetLimits,
    RenderOutput, SceneCache,
};

use crate::tile::{slice_rgba_into_tiles, RenderRequestGate, TileBatch, TileTracker};

/// Source document input for the background worker.
#[derive(Clone, Debug)]
pub enum DocumentSource {
    Bytes {
        document_id: String,
        format: Format,
        bytes: Arc<[u8]>,
    },
    File {
        document_id: String,
        format: Format,
        path: PathBuf,
    },
}

/// Request sent from the foreground viewport thread to the background worker.
#[derive(Debug)]
pub enum WorkerCommand {
    Open {
        source: DocumentSource,
        options: OpenSessionOptions,
        reply: Sender<Result<Value, HostError>>,
    },
    RenderPageTiles {
        request_id: u64,
        page: u32,
        scale: f64,
        tile_size: u32,
        cancel: CancelToken,
        reply: Sender<Result<Option<TileBatch>, HostError>>,
    },
    QueryGeometryIndex {
        revision: i64,
        layout_id: i64,
        page: u32,
        reply: Sender<Result<Value, HostError>>,
    },
    CallJson {
        request: Value,
        reply: Sender<Result<Value, HostError>>,
    },
    SaveBytes {
        revision: i64,
        reply: Sender<Result<Vec<u8>, HostError>>,
    },
    Shutdown,
}

/// Foreground handle to the background document/raster worker thread.
pub struct WorkerHandle {
    tx: Sender<WorkerCommand>,
    gate: Arc<RenderRequestGate>,
    tracker: Arc<TileTracker>,
    join: Option<JoinHandle<()>>,
}

impl WorkerHandle {
    pub fn spawn(engine: Engine) -> Self {
        let (tx, rx) = mpsc::channel::<WorkerCommand>();
        let gate = RenderRequestGate::new();
        let tracker = TileTracker::new();
        let worker_gate = Arc::clone(&gate);
        let worker_tracker = Arc::clone(&tracker);
        let join = thread::Builder::new()
            .name("wasmoffice-gpui-worker".into())
            .spawn(move || run_worker_loop(engine, rx, worker_gate, worker_tracker))
            .expect("spawn wasmoffice worker thread");
        Self {
            tx,
            gate,
            tracker,
            join: Some(join),
        }
    }

    pub fn gate(&self) -> Arc<RenderRequestGate> {
        Arc::clone(&self.gate)
    }

    pub fn tracker(&self) -> Arc<TileTracker> {
        Arc::clone(&self.tracker)
    }

    pub fn open(
        &self,
        source: DocumentSource,
        options: OpenSessionOptions,
    ) -> Result<Value, HostError> {
        let (reply_tx, reply_rx) = mpsc::channel();
        self.tx
            .send(WorkerCommand::Open {
                source,
                options,
                reply: reply_tx,
            })
            .map_err(|_| HostError::closed("Worker thread stopped"))?;
        reply_rx
            .recv()
            .map_err(|_| HostError::closed("Worker dropped open reply"))?
    }

    /// Enqueue a tiled RGBA page render. Older pending/in-flight requests are
    /// marked stale via `self.gate` and return `Ok(None)` without wasting work.
    pub fn render_page_tiles(
        &self,
        page: u32,
        scale: f64,
        tile_size: u32,
    ) -> Result<(u64, CancelToken, Receiver<Result<Option<TileBatch>, HostError>>), HostError> {
        let request_id = self.gate.next_request();
        let cancel = CancelToken::new();
        let (reply_tx, reply_rx) = mpsc::channel();
        self.tx
            .send(WorkerCommand::RenderPageTiles {
                request_id,
                page,
                scale,
                tile_size,
                cancel: cancel.clone(),
                reply: reply_tx,
            })
            .map_err(|_| HostError::closed("Worker thread stopped"))?;
        Ok((request_id, cancel, reply_rx))
    }

    pub fn query_geometry_index(
        &self,
        revision: i64,
        layout_id: i64,
        page: u32,
    ) -> Result<Value, HostError> {
        let (reply_tx, reply_rx) = mpsc::channel();
        self.tx
            .send(WorkerCommand::QueryGeometryIndex {
                revision,
                layout_id,
                page,
                reply: reply_tx,
            })
            .map_err(|_| HostError::closed("Worker thread stopped"))?;
        reply_rx
            .recv()
            .map_err(|_| HostError::closed("Worker dropped geometry reply"))?
    }

    pub fn call_json(&self, request: Value) -> Result<Value, HostError> {
        let (reply_tx, reply_rx) = mpsc::channel();
        self.tx
            .send(WorkerCommand::CallJson {
                request,
                reply: reply_tx,
            })
            .map_err(|_| HostError::closed("Worker thread stopped"))?;
        reply_rx
            .recv()
            .map_err(|_| HostError::closed("Worker dropped call reply"))?
    }

    pub fn save_bytes(&self, revision: i64) -> Result<Vec<u8>, HostError> {
        let (reply_tx, reply_rx) = mpsc::channel();
        self.tx
            .send(WorkerCommand::SaveBytes {
                revision,
                reply: reply_tx,
            })
            .map_err(|_| HostError::closed("Worker thread stopped"))?;
        reply_rx
            .recv()
            .map_err(|_| HostError::closed("Worker dropped save reply"))?
    }

    pub fn shutdown(mut self) {
        self.gate.request_shutdown();
        let _ = self.tx.send(WorkerCommand::Shutdown);
        if let Some(handle) = self.join.take() {
            let _ = handle.join();
        }
    }
}

impl Drop for WorkerHandle {
    fn drop(&mut self) {
        self.gate.request_shutdown();
        let _ = self.tx.send(WorkerCommand::Shutdown);
        if let Some(handle) = self.join.take() {
            let _ = handle.join();
        }
    }
}

struct ActiveDocument {
    document_id: String,
    session: Session,
    range_bytes: Option<Arc<[u8]>>,
    range_path: Option<PathBuf>,
}

impl ActiveDocument {
    fn open_range_reader(&self) -> Result<Option<Box<dyn RangeReader>>, HostError> {
        if let Some(path) = &self.range_path {
            let reader = FileRangeReader::open(path)?;
            Ok(Some(Box::new(reader)))
        } else if let Some(bytes) = &self.range_bytes {
            Ok(Some(Box::new(BytesRangeReader::new(bytes.to_vec()))))
        } else {
            Ok(None)
        }
    }
}

fn run_worker_loop(
    engine: Engine,
    rx: Receiver<WorkerCommand>,
    gate: Arc<RenderRequestGate>,
    tracker: Arc<TileTracker>,
) {
    let mut active: Option<ActiveDocument> = None;
    let mut scene_cache = SceneCache::new();

    while let Ok(cmd) = rx.recv() {
        match cmd {
            WorkerCommand::Open {
                source,
                options,
                reply,
            } => {
                if let Some(prev) = active.take() {
                    scene_cache.invalidate_session(&prev.document_id);
                    let _ = prev.session.close();
                }
                let result = open_document(&engine, source, &options);
                match result {
                    Ok((doc, meta)) => {
                        active = Some(doc);
                        let _ = reply.send(Ok(meta));
                    }
                    Err(err) => {
                        let _ = reply.send(Err(err));
                    }
                }
            }
            WorkerCommand::RenderPageTiles {
                request_id,
                page,
                scale,
                tile_size,
                cancel,
                reply,
            } => {
                if gate.is_stale(request_id) || cancel.is_cancelled() {
                    gate.record_cancelled();
                    let _ = reply.send(Ok(None));
                    continue;
                }
                let Some(doc) = active.as_ref() else {
                    let _ = reply.send(Err(HostError::closed("No active document session")));
                    continue;
                };
                let res = render_tiles_for_page(
                    doc,
                    &mut scene_cache,
                    &gate,
                    &tracker,
                    request_id,
                    page,
                    scale,
                    tile_size,
                    &cancel,
                );
                let _ = reply.send(res);
            }
            WorkerCommand::QueryGeometryIndex {
                revision,
                layout_id,
                page,
                reply,
            } => {
                let res = match active.as_ref() {
                    Some(doc) => {
                        let req = match doc.session.format() {
                            Format::Docx => Some(json!({
                                "operation": "docxPageGeometryIndex",
                                "revision": revision,
                                "layoutId": layout_id,
                                "page": page,
                            })),
                            Format::Pdf => Some(json!({
                                "operation": "pdfPageGeometryIndex",
                                "revision": revision,
                                "page": page,
                                "layoutId": layout_id,
                            })),
                            Format::Pptx => Some(json!({
                                "operation": "pptxPageGeometryIndex",
                                "revision": revision,
                                "page": page,
                            })),
                            Format::Xlsx => Some(json!({
                                "operation": "xlsxPageGeometryIndex",
                                "revision": revision,
                                "page": page,
                            })),
                            Format::Inspect | Format::Importer => None,
                        };
                        match req {
                            Some(payload) => doc.session.call_json(&payload, &[]),
                            None => Err(HostError::invalid_arg(
                                "Inspect and importer sessions have no page geometry index",
                            )),
                        }
                    }
                    None => Err(HostError::closed("No active document session")),
                };
                let _ = reply.send(res);
            }
            WorkerCommand::CallJson { request, reply } => {
                let res = match active.as_ref() {
                    Some(doc) => doc.session.call_json(&request, &[]),
                    None => Err(HostError::closed("No active document session")),
                };
                let _ = reply.send(res);
            }
            WorkerCommand::SaveBytes { revision, reply } => {
                let res = match active.as_ref() {
                    Some(doc) => doc.session.save_bytes(revision),
                    None => Err(HostError::closed("No active document session")),
                };
                let _ = reply.send(res);
            }
            WorkerCommand::Shutdown => break,
        }
    }

    if let Some(prev) = active.take() {
        scene_cache.invalidate_session(&prev.document_id);
        let _ = prev.session.close();
    }
    scene_cache.clear();
}

fn open_document(
    engine: &Engine,
    source: DocumentSource,
    options: &OpenSessionOptions,
) -> Result<(ActiveDocument, Value), HostError> {
    match source {
        DocumentSource::Bytes {
            document_id,
            format,
            bytes,
        } => {
            let session = engine.open_session(format)?;
            let meta = session.open_bytes(&bytes, options)?;
            Ok((
                ActiveDocument {
                    document_id,
                    session,
                    range_bytes: Some(bytes),
                    range_path: None,
                },
                meta,
            ))
        }
        DocumentSource::File {
            document_id,
            format,
            path,
        } => {
            let session = engine.open_session(format)?;
            let meta = session.open_file(&path, options)?;
            Ok((
                ActiveDocument {
                    document_id,
                    session,
                    range_bytes: None,
                    range_path: Some(path),
                },
                meta,
            ))
        }
    }
}

#[allow(clippy::too_many_arguments)]
fn render_tiles_for_page(
    doc: &ActiveDocument,
    scene_cache: &mut SceneCache,
    gate: &Arc<RenderRequestGate>,
    tracker: &Arc<TileTracker>,
    request_id: u64,
    page: u32,
    scale: f64,
    tile_size: u32,
    cancel: &CancelToken,
) -> Result<Option<TileBatch>, HostError> {
    let start = Instant::now();
    let mut reader_box = doc.open_range_reader()?;
    let target = match doc.session.format() {
        Format::Pptx => RenderTargetSpec::Slide {
            slide: page,
            rect: None,
        },
        Format::Xlsx => RenderTargetSpec::Sheet {
            sheet_id: None,
            range: None,
            max_rows: None,
            max_cols: None,
        },
        _ => RenderTargetSpec::Page { page, rect: None },
    };
    let packet = doc.session.prepare_render_scene(
        &RenderSceneRequest {
            target,
            transparent: false,
            strict_fonts: false,
            allow_hidden: false,
            max_scene_bytes: None,
            max_image_bytes: None,
        },
        reader_box.as_mut().map(|r| &mut **r as &mut dyn RangeReader),
        Some(cancel),
    )?;
    if gate.is_stale(request_id) || cancel.is_cancelled() {
        gate.record_cancelled();
        return Ok(None);
    }

    let est_w = (packet.logical_width * scale).ceil().max(1.0) as u32;
    let est_h = (packet.logical_height * scale).ceil().max(1.0) as u32;
    // Validate tile grid before allocating pixels.
    let _plan = plan_render_tiles(est_w, est_h, tile_size)
        .map_err(|e| HostError::budget("tile-plan-failed", e.to_string()))?;

    let cache_key = CacheKey::new(
        &doc.document_id,
        &packet.content_identity,
        packet.resource_generation,
        scale,
        est_w,
        est_h,
        RenderBackground::White,
    );
    let rendered = scene_cache
        .render_cached(
            cache_key,
            &packet.scene_bytes,
            &ExecuteOptions {
                scale: Some(scale),
                width: None,
                height: None,
                region_index: 0,
                target: None,
                outlines: Some(&packet.outlines),
                images: Some(&packet.images),
                background: RenderBackground::White,
                limits: RenderBudgetLimits::default(),
                output: RenderOutput::Rgba,
                cancel: None,
                tile_size: Some(tile_size),
            },
        )
        .map_err(|e| HostError::internal("raster-failed", e.to_string()))?;

    if gate.is_stale(request_id) || cancel.is_cancelled() {
        gate.record_cancelled();
        return Ok(None);
    }

    let layout_id = packet
        .target_meta
        .get("layoutId")
        .and_then(Value::as_i64)
        .unwrap_or(0);
    let tiles = slice_rgba_into_tiles(
        &rendered.bytes,
        rendered.width,
        rendered.height,
        rendered.stride,
        tile_size,
        &doc.document_id,
        packet.revision,
        layout_id,
        page,
        packet.resource_generation,
        scale,
        tracker,
    )
    .map_err(|e| HostError::internal("tile-slice-failed", e))?;

    Ok(Some(TileBatch {
        request_id,
        revision: packet.revision,
        layout_id,
        page,
        scale,
        page_width_px: rendered.width,
        page_height_px: rendered.height,
        reused_full: rendered.reused_full,
        incremental_dirty_rect: rendered.incremental_dirty_rect,
        render_time_us: start.elapsed().as_micros() as u64,
        tiles,
    }))
}

/// Core edit -> undo -> save -> reopen parity probe run against a live worker.
pub fn run_pdf_edit_undo_save_reopen_parity(worker: &WorkerHandle, pdf_bytes: Arc<[u8]>) -> Result<bool, HostError> {
    let open_meta = worker.open(
        DocumentSource::Bytes {
            document_id: "parity-pdf".into(),
            format: Format::Pdf,
            bytes: pdf_bytes,
        },
        OpenSessionOptions {
            profile: BTreeMap::new(),
            ..OpenSessionOptions::default()
        },
    )?;
    let page_id = open_meta
        .get("pages")
        .and_then(Value::as_array)
        .and_then(|arr| arr.first())
        .and_then(|p| p.get("id"))
        .and_then(Value::as_str)
        .ok_or_else(|| HostError::input("missing-page-id", "PDF open reply missing pages[0].id"))?
        .to_string();

    let rotated = worker.call_json(json!({
        "operation": "rotatePdfPages",
        "revision": 0,
        "pages": [page_id],
        "degrees": 90
    }))?;
    let rev_after_edit = rotated
        .get("revision")
        .and_then(Value::as_i64)
        .unwrap_or(1);
    let q_edited = worker.call_json(json!({ "operation": "queryPdf" }))?;
    let rot_after_edit = q_edited
        .get("pages")
        .and_then(Value::as_array)
        .and_then(|arr| arr.first())
        .and_then(|p| p.get("rotate"))
        .and_then(Value::as_f64)
        .unwrap_or(-1.0);

    let undone = worker.call_json(json!({
        "operation": "undoPdf",
        "revision": rev_after_edit
    }))?;
    let rev_after_undo = undone
        .get("revision")
        .and_then(Value::as_i64)
        .unwrap_or(rev_after_edit + 1);
    let q_undone = worker.call_json(json!({ "operation": "queryPdf" }))?;
    let rot_after_undo = q_undone
        .get("pages")
        .and_then(Value::as_array)
        .and_then(|arr| arr.first())
        .and_then(|p| p.get("rotate"))
        .and_then(Value::as_f64)
        .unwrap_or(-1.0);

    let saved = worker.save_bytes(rev_after_undo)?;
    let reopened = worker.open(
        DocumentSource::Bytes {
            document_id: "parity-pdf-reopen".into(),
            format: Format::Pdf,
            bytes: Arc::from(saved.into_boxed_slice()),
        },
        OpenSessionOptions::default(),
    )?;
    let rot_after_reopen = reopened
        .get("pages")
        .and_then(Value::as_array)
        .and_then(|arr| arr.first())
        .and_then(|p| p.get("rotate"))
        .and_then(Value::as_f64)
        .unwrap_or(-1.0);

    Ok((rot_after_edit - 90.0).abs() < 1e-6
        && rot_after_undo.abs() < 1e-6
        && rot_after_reopen.abs() < 1e-6)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn create_sample_pdf(engine: &Engine) -> Arc<[u8]> {
        let session = engine.open_session(Format::Pdf).expect("open pdf session");
        let budget = session
            .call_json(&json!({ "operation": "defaultPdfBudget" }), &[])
            .expect("defaultPdfBudget");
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
            .expect("createPdf");
        let bytes = session.save_bytes(0).expect("savePdf");
        session.close().expect("close pdf session");
        Arc::from(bytes.into_boxed_slice())
    }

    #[test]
    fn worker_renders_immutable_tiles_cancels_stale_and_matches_core_parity() {
        let engine = Engine::init().expect("engine init");
        let pdf_bytes = create_sample_pdf(&engine);
        let worker = WorkerHandle::spawn(engine);
        let tracker = worker.tracker();

        worker
            .open(
                DocumentSource::Bytes {
                    document_id: "worker-test".into(),
                    format: Format::Pdf,
                    bytes: Arc::clone(&pdf_bytes),
                },
                OpenSessionOptions::default(),
            )
            .expect("worker open");

        // Enqueue 3 rapid requests; earlier ones should be marked stale and return Ok(None).
        let (_r1, _c1, rx1) = worker.render_page_tiles(1, 0.5, 128).expect("render 1");
        let (_r2, _c2, rx2) = worker.render_page_tiles(1, 0.75, 128).expect("render 2");
        let (_r3, _c3, rx3) = worker.render_page_tiles(1, 1.0, 128).expect("render 3");
        let _ = rx1.recv().expect("r1 recv").expect("r1 ok");
        let _ = rx2.recv().expect("r2 recv").expect("r2 ok");
        let batch = rx3
            .recv()
            .expect("r3 recv")
            .expect("r3 ok")
            .expect("latest batch present");
        assert!(!batch.tiles.is_empty());
        assert!(tracker.live_buffers() > 0);
        assert!(worker.gate().cancelled_count() >= 1);

        drop(batch);
        assert_eq!(tracker.live_buffers(), 0);
        assert_eq!(tracker.live_bytes(), 0);

        let parity_ok =
            run_pdf_edit_undo_save_reopen_parity(&worker, pdf_bytes).expect("parity probe");
        assert!(parity_ok);
        worker.shutdown();
    }
}
