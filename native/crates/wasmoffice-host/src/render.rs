//! Immutable scene packet preparation matching `packages/node/src/worker-raster.ts`.

use std::collections::{HashMap, HashSet};
use std::sync::Arc;

use serde_json::{json, Value};
use wasmoffice_raster::{decode_region_commands, parse_scene_index, DecodedRasterImage, DrawCommand};

use crate::error::{CancelToken, HostError};
use crate::io::sha256_hex;
use crate::range::RangeReader;
use crate::session::{Format, Session};

const DEFAULT_MAX_IMAGE_BYTES: usize = 64 * 1024 * 1024;

/// Format-specific render target selector.
#[derive(Clone, Debug)]
pub enum RenderTargetSpec {
    Page {
        page: u32,
        rect: Option<[f64; 4]>,
    },
    Slide {
        slide: u32,
        rect: Option<[f64; 4]>,
    },
    Sheet {
        sheet_id: Option<String>,
        range: Option<String>,
        max_rows: Option<u32>,
        max_cols: Option<u32>,
    },
    SheetPage {
        sheet_id: String,
        page: u32,
        range: Option<String>,
    },
}

/// Request options for preparing an immutable `ScenePacket`.
#[derive(Clone, Debug)]
pub struct RenderSceneRequest {
    pub target: RenderTargetSpec,
    pub transparent: bool,
    pub strict_fonts: bool,
    pub allow_hidden: bool,
    pub max_scene_bytes: Option<usize>,
    pub max_image_bytes: Option<usize>,
}

/// Thread-safe, immutable scene bundle ready for `wasmoffice-raster`.
#[derive(Clone, Debug)]
pub struct ScenePacket {
    pub session_id: u64,
    pub format: Format,
    pub revision: i64,
    pub resource_generation: u64,
    pub content_identity: String,
    pub scene_bytes: Arc<[u8]>,
    pub outlines: Arc<HashMap<String, String>>,
    pub images: Arc<HashMap<String, DecodedRasterImage>>,
    pub logical_width: f64,
    pub logical_height: f64,
    pub transform: [f64; 6],
    pub target_meta: Value,
    pub font_substitutions: Value,
    pub degradations: Value,
    pub total_count: Option<i64>,
}

struct ImageMeta {
    key: String,
    width: Option<u32>,
    height: Option<u32>,
    raw_bytes: usize,
}

struct PdfLayoutGuard<'a> {
    session: &'a Session,
    layout_id: Option<i64>,
}

impl<'a> PdfLayoutGuard<'a> {
    fn new(session: &'a Session, layout_id: Option<i64>) -> Self {
        Self { session, layout_id }
    }

    fn release(&mut self) {
        if let Some(id) = self.layout_id.take() {
            let _ = self
                .session
                .call_json(&json!({ "operation": "releasePdfView", "layoutId": id }), &[]);
        }
    }
}

impl Drop for PdfLayoutGuard<'_> {
    fn drop(&mut self) {
        self.release();
    }
}

fn rect_to_json(rect: [f64; 4]) -> Value {
    json!({
        "x": rect[0],
        "y": rect[1],
        "width": rect[2],
        "height": rect[3],
    })
}

fn parse_transform(raw: Option<&Value>) -> Result<[f64; 6], HostError> {
    let obj = raw
        .and_then(Value::as_object)
        .ok_or_else(|| HostError::input("invalid-scene", "Render metadata missing transform"))?;
    let get = |k: &str| -> Result<f64, HostError> {
        obj.get(k)
            .and_then(Value::as_f64)
            .filter(|v| v.is_finite())
            .ok_or_else(|| HostError::input("invalid-scene", format!("Invalid transform.{k}")))
    };
    Ok([get("a")?, get("b")?, get("c")?, get("d")?, get("e")?, get("f")?])
}

fn merge_outlines_value(raw: Option<&Value>, dest: &mut HashMap<String, String>) {
    let Some(val) = raw else { return };
    match val {
        Value::Object(map) => {
            for (k, v) in map {
                if let Some(s) = v.as_str() {
                    dest.insert(k.clone(), s.to_string());
                }
            }
        }
        Value::Array(items) => {
            for item in items {
                if let (Some(k), Some(p)) = (
                    item.get("key").and_then(Value::as_str),
                    item.get("path").and_then(Value::as_str),
                ) {
                    dest.insert(k.to_string(), p.to_string());
                }
            }
        }
        _ => {}
    }
}

fn scan_missing_outlines(
    commands: &[DrawCommand],
    known: &HashMap<String, String>,
    missing: &mut HashSet<String>,
) {
    for cmd in commands {
        match cmd {
            DrawCommand::Glyphs { runs, .. } => {
                for run in runs {
                    for glyph in &run.glyphs {
                        if !glyph.outline.is_empty() && !known.contains_key(&glyph.outline) {
                            missing.insert(glyph.outline.clone());
                        }
                    }
                }
            }
            DrawCommand::Layer { commands, .. }
            | DrawCommand::Tile { commands, .. }
            | DrawCommand::ChartTile { commands, .. } => {
                scan_missing_outlines(commands, known, missing);
            }
            DrawCommand::Mask { mask, commands, .. } => {
                scan_missing_outlines(commands, known, missing);
                scan_missing_outlines(mask, known, missing);
            }
            _ => {}
        }
    }
}

fn collect_missing_outline_keys(
    scene_bytes: &[u8],
    known: &HashMap<String, String>,
    target_label: &str,
) -> HashSet<String> {
    let mut missing = HashSet::new();
    if scene_bytes.len() < 28 {
        return missing;
    }
    let Ok(index) = parse_scene_index(scene_bytes, target_label) else {
        return missing;
    };
    if index.regions.is_empty() {
        return missing;
    }
    let Ok(commands) = decode_region_commands(scene_bytes, &index, 0, target_label) else {
        return missing;
    };
    scan_missing_outlines(&commands, known, &mut missing);
    missing
}

fn extract_image_entries(meta: &Value) -> Vec<ImageMeta> {
    let mut dims_by_key: HashMap<String, (Option<u32>, Option<u32>, usize)> = HashMap::new();
    if let Some(arr) = meta.get("imageDimensions").and_then(Value::as_array) {
        for item in arr {
            let Some(key) = item.get("key").and_then(Value::as_str).filter(|s| !s.is_empty()) else {
                continue;
            };
            let w = item
                .get("width")
                .and_then(Value::as_u64)
                .and_then(|v| u32::try_from(v).ok())
                .filter(|&v| v > 0);
            let h = item
                .get("height")
                .and_then(Value::as_u64)
                .and_then(|v| u32::try_from(v).ok())
                .filter(|&v| v > 0);
            let raw_bytes = item
                .get("rawBytes")
                .and_then(Value::as_u64)
                .and_then(|v| usize::try_from(v).ok())
                .unwrap_or(0);
            dims_by_key.insert(key.to_string(), (w, h, raw_bytes));
        }
    }

    let mut out = Vec::new();
    let Some(arr) = meta.get("images").and_then(Value::as_array) else {
        return out;
    };
    for item in arr {
        match item {
            Value::String(key) if !key.is_empty() => {
                let (w, h, raw_bytes) = dims_by_key.get(key).copied().unwrap_or((None, None, 0));
                out.push(ImageMeta {
                    key: key.clone(),
                    width: w,
                    height: h,
                    raw_bytes,
                });
            }
            Value::Object(obj) => {
                let Some(key) = obj.get("key").and_then(Value::as_str).filter(|s| !s.is_empty()) else {
                    continue;
                };
                let (fw, fh, fraw) = dims_by_key.get(key).copied().unwrap_or((None, None, 0));
                let w = obj
                    .get("width")
                    .and_then(Value::as_u64)
                    .and_then(|v| u32::try_from(v).ok())
                    .filter(|&v| v > 0)
                    .or(fw);
                let h = obj
                    .get("height")
                    .and_then(Value::as_u64)
                    .and_then(|v| u32::try_from(v).ok())
                    .filter(|&v| v > 0)
                    .or(fh);
                let raw_bytes = obj
                    .get("rawBytes")
                    .and_then(Value::as_u64)
                    .and_then(|v| usize::try_from(v).ok())
                    .unwrap_or(fraw);
                out.push(ImageMeta {
                    key: key.to_string(),
                    width: w,
                    height: h,
                    raw_bytes,
                });
            }
            _ => {}
        }
    }
    out
}

fn build_target_label(format: Format, target: &Value) -> String {
    let kind = target
        .get("kind")
        .and_then(Value::as_str)
        .unwrap_or_else(|| format.as_str());
    match kind {
        "page" => {
            let p = target.get("page").and_then(Value::as_u64).unwrap_or(1);
            format!("{}:page:{p}", format.as_str())
        }
        "slide" => {
            let s = target.get("slide").and_then(Value::as_u64).unwrap_or(1);
            format!("pptx:slide:{s}")
        }
        "sheetPage" => {
            let sid = target.get("sheetId").and_then(Value::as_str).unwrap_or("");
            let p = target.get("page").and_then(Value::as_u64).unwrap_or(1);
            format!("xlsx:sheetPage:{sid}:{p}")
        }
        _ => {
            let sid = target.get("sheetId").and_then(Value::as_str).unwrap_or("");
            format!("xlsx:sheet:{sid}")
        }
    }
}

fn extract_total_count(meta: &Value, target: &Value) -> Option<i64> {
    meta.get("pageCount")
        .and_then(Value::as_i64)
        .or_else(|| target.get("pageCount").and_then(Value::as_i64))
        .or_else(|| meta.get("slideCount").and_then(Value::as_i64))
}

impl Session {
    /// Prepare an immutable `ScenePacket` with resolved outlines and decoded RGBA images.
    pub fn prepare_render_scene(
        &self,
        request: &RenderSceneRequest,
        mut source_reader: Option<&mut dyn RangeReader>,
        cancel: Option<&CancelToken>,
    ) -> Result<ScenePacket, HostError> {
        if let Some(tok) = cancel {
            tok.check()?;
        }
        let format = self.format();
        if matches!(format, Format::Inspect | Format::Importer) {
            return Err(HostError::invalid_arg(
                "Inspect and Importer sessions cannot render scenes",
            ));
        }
        let profile = self.profile();
        let resource_generation = self.resource_generation();

        let xlsx_init_sheet = if format == Format::Xlsx {
            let mut sheet_id = match &request.target {
                RenderTargetSpec::Sheet { sheet_id, .. } => sheet_id.clone(),
                RenderTargetSpec::SheetPage { sheet_id, .. } => Some(sheet_id.clone()),
                _ => None,
            };
            if sheet_id.is_none() {
                let query = self.call_maybe_ranged(
                    &json!({ "operation": "queryXlsx" }),
                    &[],
                    source_reader.as_deref_mut(),
                    cancel,
                )?;
                if let Some(sheets) = query.get("sheets").and_then(Value::as_array) {
                    sheet_id = sheets
                        .iter()
                        .find(|s| s.get("state").and_then(Value::as_str) == Some("visible"))
                        .or_else(|| sheets.first())
                        .and_then(|s| s.get("id").and_then(Value::as_str))
                        .map(ToOwned::to_owned);
                }
            }
            if !self.xlsx_font_context_ready() {
                if let Some(sid) = &sheet_id {
                    let vp_req = json!({
                        "operation": "viewportXlsx",
                        "sheet": sid,
                        "scrollX": 0,
                        "scrollY": 0,
                        "width": 90,
                        "height": 45,
                        "reveal": false,
                        "profile": profile,
                    });
                    let vp = self.call_maybe_ranged(
                        &vp_req,
                        &[],
                        source_reader.as_deref_mut(),
                        cancel,
                    )?;
                    self.set_xlsx_font_context_ready(true);
                    let mut cached = HashMap::new();
                    merge_outlines_value(vp.get("outlines"), &mut cached);
                    self.merge_cached_outlines(&cached);
                }
            }
            sheet_id
        } else {
            None
        };

        let max_image_bytes = request.max_image_bytes.unwrap_or(DEFAULT_MAX_IMAGE_BYTES);
        let pdf_limit_cap = request
            .max_scene_bytes
            .unwrap_or(Session::default_pdf_limit_cap() as usize)
            .min(Session::default_pdf_limit_cap() as usize) as i32;

        let render_req = match (format, &request.target) {
            (Format::Docx, RenderTargetSpec::Page { page, rect }) => {
                let mut req = json!({
                    "operation": "renderDocxTarget",
                    "page": page,
                    "profile": profile,
                    "transparent": request.transparent,
                    "strictFonts": request.strict_fonts,
                });
                if let Some(r) = rect {
                    req["rect"] = rect_to_json(*r);
                }
                req
            }
            (
                Format::Xlsx,
                RenderTargetSpec::Sheet {
                    sheet_id,
                    range,
                    max_rows,
                    max_cols,
                },
            ) => {
                let mut req = json!({
                    "operation": "renderXlsxTarget",
                    "allowHidden": request.allow_hidden,
                    "transparent": request.transparent,
                    "strictFonts": request.strict_fonts,
                });
                if let Some(sid) = sheet_id.as_ref().or(xlsx_init_sheet.as_ref()) {
                    req["sheetId"] = Value::String(sid.clone());
                }
                if let Some(rng) = range {
                    req["range"] = Value::String(rng.clone());
                }
                if let Some(mr) = max_rows {
                    req["maxRows"] = json!(mr);
                }
                if let Some(mc) = max_cols {
                    req["maxCols"] = json!(mc);
                }
                req
            }
            (
                Format::Xlsx,
                RenderTargetSpec::SheetPage {
                    sheet_id,
                    page,
                    range,
                },
            ) => {
                let mut req = json!({
                    "operation": "renderXlsxTarget",
                    "sheetId": sheet_id,
                    "page": page,
                    "allowHidden": request.allow_hidden,
                    "transparent": request.transparent,
                    "strictFonts": request.strict_fonts,
                });
                if let Some(rng) = range {
                    req["range"] = Value::String(rng.clone());
                }
                req
            }
            (Format::Pptx, RenderTargetSpec::Slide { slide, rect }) => {
                let mut req = json!({
                    "operation": "renderPptxTarget",
                    "slide": slide,
                    "allowHidden": request.allow_hidden,
                    "transparent": request.transparent,
                    "strictFonts": request.strict_fonts,
                    "profile": profile,
                });
                if let Some(r) = rect {
                    req["rect"] = rect_to_json(*r);
                }
                req
            }
            (Format::Pdf, RenderTargetSpec::Page { page, rect }) => {
                let mut req = json!({
                    "operation": "renderPdfTarget",
                    "page": page,
                    "transparent": request.transparent,
                    "strictFonts": request.strict_fonts,
                    "profile": profile,
                    "maxImageBytes": max_image_bytes.min(i32::MAX as usize) as i32,
                    "maxSceneBytes": pdf_limit_cap,
                    "deferFlateDecode": true,
                });
                if let Some(r) = rect {
                    req["rect"] = rect_to_json(*r);
                }
                req
            }
            _ => {
                return Err(HostError::invalid_arg(format!(
                    "Render target does not match format {}",
                    format.as_str()
                )));
            }
        };

        let (raw_result, scene_result) = {
            let mut inner = self.lock_inner()?;
            let raw = inner.call_maybe_ranged(
                format,
                &render_req,
                &[],
                source_reader.as_deref_mut(),
                cancel,
            )?;
            let layout_id = if format == Format::Pdf {
                raw.get("meta")
                    .and_then(|m| m.get("layoutId"))
                    .and_then(Value::as_i64)
                    .filter(|&id| id >= 0)
            } else {
                None
            };
            let take = (|| -> Result<Vec<u8>, HostError> {
                if let Some(tok) = cancel {
                    tok.check()?;
                }
                let scene_slot = raw
                    .get("sceneSlot")
                    .and_then(Value::as_i64)
                    .and_then(|v| i32::try_from(v).ok())
                    .ok_or_else(|| {
                        HostError::input("invalid-scene", "Render response missing sceneSlot")
                    })?;
                inner
                    .take_required_output(scene_slot, "Render scene")
                    .map_err(|e| HostError::input("invalid-scene", e.message))
            })();
            if take.is_err() {
                if let Some(id) = layout_id {
                    let _ = inner.call_json(&json!({ "operation": "releasePdfView", "layoutId": id }), &[]);
                }
            }
            (raw, take)
        };
        let scene_vec = scene_result?;
        let meta = raw_result
            .get("meta")
            .filter(|v| v.is_object())
            .cloned()
            .ok_or_else(|| {
                HostError::input("invalid-scene", "Render response missing metadata object")
            })?;
        let pdf_layout_id = if format == Format::Pdf {
            meta.get("layoutId")
                .and_then(Value::as_i64)
                .filter(|&id| id >= 0)
        } else {
            None
        };
        let mut pdf_guard = PdfLayoutGuard::new(self, pdf_layout_id);
        if let Some(max_scene) = request.max_scene_bytes {
            if scene_vec.len() > max_scene {
                return Err(HostError::budget(
                    "limit-exceeded",
                    format!(
                        "Scene buffer ({} bytes) exceeds max_scene_bytes ({max_scene})",
                        scene_vec.len()
                    ),
                ));
            }
        }

        let target_meta = meta
            .get("target")
            .filter(|v| v.is_object())
            .cloned()
            .ok_or_else(|| {
                HostError::input("invalid-scene", "Render metadata missing target descriptor")
            })?;
        let logical_width = meta
            .get("width")
            .and_then(Value::as_f64)
            .filter(|v| v.is_finite())
            .ok_or_else(|| HostError::input("invalid-scene", "Invalid render width"))?;
        let logical_height = meta
            .get("height")
            .and_then(Value::as_f64)
            .filter(|v| v.is_finite())
            .ok_or_else(|| HostError::input("invalid-scene", "Invalid render height"))?;
        if logical_width <= 0.0 || logical_height <= 0.0 {
            return Err(HostError::input(
                "empty-target",
                "Render target has empty bounds or does not intersect page",
            ));
        }
        let revision = meta
            .get("revision")
            .and_then(Value::as_i64)
            .ok_or_else(|| HostError::input("invalid-scene", "Invalid render revision"))?;
        let transform = parse_transform(meta.get("transform"))?;
        let font_substitutions = meta
            .get("fontSubstitutions")
            .cloned()
            .unwrap_or_else(|| Value::Array(Vec::new()));
        let degradations = meta
            .get("degradations")
            .cloned()
            .unwrap_or_else(|| Value::Array(Vec::new()));
        let total_count = extract_total_count(&meta, &target_meta);
        let target_label = build_target_label(format, &target_meta);

        // Merge cached outlines + response meta outlines, then resolve any missing outline keys.
        let mut outlines_map = self.cached_outlines_snapshot();
        merge_outlines_value(meta.get("outlines"), &mut outlines_map);
        let missing = collect_missing_outline_keys(&scene_vec, &outlines_map, &target_label);
        if !missing.is_empty() {
            let mut fetched = HashMap::new();
            match format {
                Format::Docx => {
                    let page_idx = match &request.target {
                        RenderTargetSpec::Page { page, .. } => page.saturating_sub(1),
                        _ => 0,
                    };
                    let layout_res = self.call_maybe_ranged(
                        &json!({
                            "operation": "layout",
                            "profile": profile,
                            "viewPage": page_idx,
                        }),
                        &[],
                        source_reader.as_deref_mut(),
                        cancel,
                    )?;
                    merge_outlines_value(layout_res.get("outlines"), &mut fetched);
                }
                Format::Xlsx => {
                    if let Some(sid) = target_meta.get("sheetId").and_then(Value::as_str) {
                        static OUTLINE_FETCH_SEQ: std::sync::atomic::AtomicUsize =
                            std::sync::atomic::AtomicUsize::new(0);
                        let refetch_width = 91
                            + (OUTLINE_FETCH_SEQ.fetch_add(1, std::sync::atomic::Ordering::Relaxed)
                                & 1);
                        let vp = self.call_maybe_ranged(
                            &json!({
                                "operation": "viewportXlsx",
                                "sheet": sid,
                                "scrollX": 0,
                                "scrollY": 0,
                                "width": refetch_width,
                                "height": 45,
                                "reveal": false,
                                "profile": profile,
                            }),
                            &[],
                            source_reader.as_deref_mut(),
                            cancel,
                        )?;
                        merge_outlines_value(vp.get("outlines"), &mut fetched);
                    }
                }
                Format::Pptx => {
                    let fallback_req = match target_meta.get("part").and_then(Value::as_str) {
                        Some(part) => json!({
                            "operation": "previewPptx",
                            "revision": revision,
                            "slide": part,
                            "profile": profile,
                        }),
                        None => json!({
                            "operation": "layoutPptx",
                            "profile": profile,
                        }),
                    };
                    let res = self.call_maybe_ranged(
                        &fallback_req,
                        &[],
                        source_reader.as_deref_mut(),
                        cancel,
                    )?;
                    merge_outlines_value(res.get("outlines"), &mut fetched);
                }
                Format::Pdf | Format::Inspect | Format::Importer => {}
            }
            if !fetched.is_empty() {
                self.merge_cached_outlines(&fetched);
                for (k, v) in fetched {
                    outlines_map.entry(k).or_insert(v);
                }
            }
        }

        if let Some(tok) = cancel {
            tok.check()?;
        }

        // Decode referenced images while PDF layout view is still pinned.
        let image_entries = extract_image_entries(&meta);
        let mut images_map = HashMap::with_capacity(image_entries.len());
        let mut temp_pdf_guard = PdfLayoutGuard::new(self, None);
        if !image_entries.is_empty() {
            let active_pdf_layout_id = if format == Format::Pdf {
                if let Some(id) = pdf_layout_id {
                    Some(id)
                } else {
                    let mut page_id = target_meta
                        .get("pageId")
                        .and_then(Value::as_str)
                        .unwrap_or("")
                        .to_string();
                    if page_id.is_empty() {
                        let q = self.call_maybe_ranged(
                            &json!({ "operation": "queryPdf" }),
                            &[],
                            source_reader.as_deref_mut(),
                            cancel,
                        )?;
                        let page_idx = target_meta
                            .get("page")
                            .and_then(Value::as_u64)
                            .unwrap_or(1)
                            .saturating_sub(1) as usize;
                        if let Some(pages) = q.get("pages").and_then(Value::as_array) {
                            page_id = pages
                                .get(page_idx)
                                .or_else(|| pages.first())
                                .and_then(|p| p.get("id").and_then(Value::as_str))
                                .unwrap_or("")
                                .to_string();
                        }
                    }
                    let layout = self.call_maybe_ranged(
                        &json!({
                            "operation": "renderPdfPage",
                            "revision": revision,
                            "page": page_id,
                            "profile": profile,
                            "activate": false,
                            "reuse": true,
                        }),
                        &[],
                        source_reader.as_deref_mut(),
                        cancel,
                    )?;
                    let id = layout.get("id").and_then(Value::as_i64);
                    if layout.get("reused").and_then(Value::as_bool) != Some(true) {
                        temp_pdf_guard.layout_id = id;
                    }
                    id
                }
            } else {
                None
            };

            let mut cumulative_image_bytes: usize = 0;
            for img_meta in image_entries {
                if let Some(tok) = cancel {
                    tok.check()?;
                }
                let remaining = max_image_bytes.saturating_sub(cumulative_image_bytes);
                let mut per_image_cap = remaining.min(i32::MAX as usize);
                if let (Some(w), Some(h)) = (img_meta.width, img_meta.height) {
                    let est = u64::from(w)
                        .checked_mul(u64::from(h))
                        .and_then(|px| px.checked_mul(4))
                        .ok_or_else(|| {
                            HostError::budget(
                                "limit-exceeded",
                                format!("Image \"{}\" dimensions overflow RGBA budget", img_meta.key),
                            )
                        })?;
                    let peak = est.saturating_add(img_meta.raw_bytes as u64);
                    if est > remaining as u64 {
                        return Err(HostError::budget(
                            "limit-exceeded",
                            format!(
                                "Image \"{}\" ({est} bytes) exceeds remaining image budget ({remaining})",
                                img_meta.key
                            ),
                        ));
                    }
                    per_image_cap = peak.min(remaining as u64).min(i32::MAX as u64) as usize;
                }
                let cap_i32 = per_image_cap as i32;
                let (width, height, rgba) = match format {
                    Format::Docx => {
                        let (res, bytes) = self.call_maybe_ranged_take_output(
                            &json!({
                                "operation": "decodeDocxImageRgba",
                                "key": img_meta.key,
                                "maxBytes": cap_i32,
                            }),
                            &[],
                            source_reader.as_deref_mut(),
                            cancel,
                            "bytes",
                            "Image decode",
                        )?;
                        validate_decoded_rgba(&res, bytes, &img_meta.key)?
                    }
                    Format::Xlsx => {
                        let (res, bytes) = self.call_maybe_ranged_take_output(
                            &json!({
                                "operation": "decodeXlsxImageRgba",
                                "key": img_meta.key,
                                "maxBytes": cap_i32,
                            }),
                            &[],
                            source_reader.as_deref_mut(),
                            cancel,
                            "bytes",
                            "Image decode",
                        )?;
                        validate_decoded_rgba(&res, bytes, &img_meta.key)?
                    }
                    Format::Pptx => {
                        let (res, bytes) = self.call_maybe_ranged_take_output(
                            &json!({
                                "operation": "decodePptxImageRgba",
                                "key": img_meta.key,
                                "maxBytes": cap_i32,
                            }),
                            &[],
                            source_reader.as_deref_mut(),
                            cancel,
                            "bytes",
                            "Image decode",
                        )?;
                        validate_decoded_rgba(&res, bytes, &img_meta.key)?
                    }
                    Format::Pdf => {
                        let lid = active_pdf_layout_id.ok_or_else(|| {
                            HostError::internal("missing-layout-id", "PDF image decode missing layoutId")
                        })?;
                        let mut inner = self.lock_inner()?;
                        let res = inner.call_maybe_ranged(
                            format,
                            &json!({
                                "operation": "imagePdf",
                                "layoutId": lid,
                                "key": img_meta.key,
                                "maxBytes": cap_i32,
                            }),
                            &[],
                            source_reader.as_deref_mut(),
                            cancel,
                        )?;
                        let kind = res.get("kind").and_then(Value::as_str).unwrap_or("");
                        if kind != "rgba" {
                            return Err(HostError::input(
                                "unsupported-image",
                                format!(
                                    "PDF image \"{}\" uses {kind} encoding without core RGBA decoding",
                                    img_meta.key
                                ),
                            ));
                        }
                        let slot = res
                            .get("bytes")
                            .and_then(Value::as_i64)
                            .and_then(|v| i32::try_from(v).ok())
                            .ok_or_else(|| {
                                HostError::input(
                                    "invalid-image",
                                    format!("Missing image byte slot for \"{}\"", img_meta.key),
                                )
                            })?;
                        let bytes = inner
                            .take_required_output(slot, "Image decode")
                            .map_err(|e| HostError::input("invalid-image", e.message))?;
                        drop(inner);
                        validate_decoded_rgba(&res, bytes, &img_meta.key)?
                    }
                    Format::Inspect | Format::Importer => unreachable!(),
                };
                cumulative_image_bytes = cumulative_image_bytes.saturating_add(rgba.len());
                images_map.insert(
                    img_meta.key,
                    DecodedRasterImage {
                        width,
                        height,
                        rgba,
                        colors: None,
                    },
                );
            }
        }
        temp_pdf_guard.release();
        pdf_guard.release();

        let content_identity = sha256_hex(&scene_vec);

        Ok(ScenePacket {
            session_id: self.session_id(),
            format,
            revision,
            resource_generation,
            content_identity,
            scene_bytes: Arc::from(scene_vec),
            outlines: Arc::new(outlines_map),
            images: Arc::new(images_map),
            logical_width,
            logical_height,
            transform,
            target_meta,
            font_substitutions,
            degradations,
            total_count,
        })
    }
}

fn validate_decoded_rgba(
    res: &Value,
    rgba: Vec<u8>,
    key: &str,
) -> Result<(u32, u32, Vec<u8>), HostError> {
    let width = res
        .get("width")
        .and_then(Value::as_u64)
        .and_then(|v| u32::try_from(v).ok())
        .filter(|&v| v > 0)
        .ok_or_else(|| {
            HostError::input("invalid-image", format!("Invalid image width for \"{key}\""))
        })?;
    let height = res
        .get("height")
        .and_then(Value::as_u64)
        .and_then(|v| u32::try_from(v).ok())
        .filter(|&v| v > 0)
        .ok_or_else(|| {
            HostError::input("invalid-image", format!("Invalid image height for \"{key}\""))
        })?;
    let expected = usize::try_from(
        u64::from(width)
            .checked_mul(u64::from(height))
            .and_then(|px| px.checked_mul(4))
            .unwrap_or(u64::MAX),
    )
    .unwrap_or(usize::MAX);
    if rgba.len() != expected {
        return Err(HostError::input(
            "invalid-image",
            format!(
                "Image \"{key}\" RGBA byte length {} does not match {width}x{height}x4 ({expected})",
                rgba.len()
            ),
        ));
    }
    Ok((width, height, rgba))
}
