//! Safe, thread-aware Rust host library over `wasmoffice-sys` and `wasmoffice-raster`.
//!
//! Provides session lifecycle management, 64-bit safe range reading, atomic verified
//! file writes, deterministic font loading/fingerprinting, immutable `ScenePacket`
//! preparation, quick/full document inspection, and durable transaction journals.

pub mod error;
pub mod fonts;
pub mod importer;
pub mod inspect;
pub mod io;
pub mod journal;
#[path = "protocol.generated.rs"]
pub mod protocol;
pub mod range;
pub mod render;
pub mod session;
mod session_fonts;
mod session_io;

pub use error::{CancelToken, ErrorKind, HostError};
pub use fonts::{
    font_fingerprint, font_pack_fingerprint, has_woff2_magic, load_font_pack,
    parse_pending_envelope, validate_manifest_rel_path, FontCommitPhase, FontManifestFile,
    FontPackSource, FontPendingEnvelope, FontPendingRequestItem, FontSource,
    DEFAULT_MAX_FETCH_ROUNDS_PER_STAGE, MAX_FONT_COUNT, MAX_FONT_FILE_BYTES,
    MAX_FONT_MANIFEST_BYTES, MAX_TOTAL_FONT_BYTES,
};
pub use importer::{
    import_external_bytes, ImportBudget, ImportExternalOptions, ImportExternalResult,
};
pub use inspect::{inspect_bytes, inspect_path, InspectOptions};
pub use io::{
    atomic_write_bytes, check_output_path, paths_overlap, sha256_file_hex, sha256_hex,
    verify_output_bytes, WriteOptions,
};
pub use journal::{TransactionJournal, JOURNAL_SCHEMA};
pub use range::{parse_range_required, BytesRangeReader, FileRangeReader, RangeReader};
pub use render::{RenderSceneRequest, RenderTargetSpec, ScenePacket};
pub use session::{Engine, Format, OpenSessionOptions, Session};

#[cfg(test)]
mod tests {
    use std::fs;
    use std::path::{Path, PathBuf};
    use std::sync::atomic::{AtomicU64, Ordering};
    use std::thread;

    use serde_json::{json, Value};
    use wasmoffice_raster::{
        execute_flat_scene, ExecuteOptions, RenderBackground, RenderBudgetLimits, RenderOutput,
    };

    use super::*;

    static TEST_DIR_SEQ: AtomicU64 = AtomicU64::new(1);

    struct TestDir(PathBuf);

    impl TestDir {
        fn new(label: &str) -> Self {
            let seq = TEST_DIR_SEQ.fetch_add(1, Ordering::Relaxed);
            let dir = std::env::temp_dir().join(format!(
                "wasmoffice-host-test-{label}-{}-{seq}",
                std::process::id()
            ));
            fs::create_dir_all(&dir).expect("create temp test dir");
            Self(dir)
        }

        fn path(&self) -> &Path {
            &self.0
        }
    }

    impl Drop for TestDir {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    fn create_sample_docx(engine: &Engine) -> Vec<u8> {
        let s = engine.open_session(Format::Docx).expect("open docx");
        let budget = s.call_json(&json!({ "operation": "budget" }), &[]).expect("docx budget");
        s.call_json(&json!({ "operation": "createDocx", "budget": budget }), &[])
            .expect("createDocx");
        let bytes = s.save_bytes(0).expect("saveDocx");
        s.close().expect("close docx");
        bytes
    }

    fn create_sample_xlsx(engine: &Engine) -> Vec<u8> {
        let s = engine.open_session(Format::Xlsx).expect("open xlsx");
        let budget = s.call_json(&json!({ "operation": "budget" }), &[]).expect("xlsx budget");
        let seed = [7u8; 32];
        s.call_json(
            &json!({ "operation": "createXlsx", "budget": budget, "randomSeed": 0 }),
            &[&seed],
        )
        .expect("createXlsx");
        let bytes = s.save_bytes(0).expect("saveXlsx");
        s.close().expect("close xlsx");
        bytes
    }

    fn create_sample_pptx(engine: &Engine) -> Vec<u8> {
        let s = engine.open_session(Format::Pptx).expect("open pptx");
        let budget = s.call_json(&json!({ "operation": "budget" }), &[]).expect("pptx budget");
        s.call_json(&json!({ "operation": "createPptx", "budget": budget }), &[])
            .expect("createPptx");
        let bytes = s.save_bytes(0).expect("savePptx");
        s.close().expect("close pptx");
        bytes
    }

    fn create_sample_pdf(engine: &Engine) -> Vec<u8> {
        let s = engine.open_session(Format::Pdf).expect("open pdf");
        let budget = s
            .call_json(&json!({ "operation": "defaultPdfBudget" }), &[])
            .expect("pdf budget");
        s.call_json(
            &json!({
                "operation": "createPdf",
                "width": 612,
                "height": 792,
                "budget": budget
            }),
            &[],
        )
        .expect("createPdf");
        let bytes = s.save_bytes(0).expect("savePdf");
        s.close().expect("close pdf");
        bytes
    }

    fn bundled_font_dir() -> Option<PathBuf> {
        let candidate = Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("..")
            .join("..")
            .join("..")
            .join("packages")
            .join("wasm")
            .join("dist")
            .join("fonts");
        if candidate.is_dir() {
            Some(candidate)
        } else {
            None
        }
    }

    #[test]
    fn parse_range_required_handles_64bit_and_legacy_forms() {
        let large = json!({
            "code": "source-range-required",
            "part": "5000000000:4096",
            "offset": -1,
            "message": "Source range required"
        });
        assert_eq!(parse_range_required(&large).unwrap(), (5_000_000_000u64, 4096));

        let legacy = json!({
            "code": "source-range-required",
            "part": "1234",
            "offset": 65536,
            "message": "Source range required"
        });
        assert_eq!(parse_range_required(&legacy).unwrap(), (65_536u64, 1234));

        let bad_neg = json!({
            "part": "100",
            "offset": -1,
        });
        assert!(parse_range_required(&bad_neg).is_err());

        let zero_len = json!({
            "part": "10:0",
            "offset": -1,
        });
        assert!(parse_range_required(&zero_len).is_err());

        let too_large = json!({
            "part": "0:67108865",
            "offset": -1,
        });
        assert_eq!(
            parse_range_required(&too_large).unwrap_err().kind,
            ErrorKind::Budget
        );
    }

    #[test]
    fn cancel_token_and_error_classification() {
        let token = CancelToken::new();
        assert!(!token.is_cancelled());
        token.check().unwrap();
        let cloned = token.clone();
        cloned.cancel();
        assert!(token.is_cancelled());
        assert_eq!(token.check().unwrap_err().kind, ErrorKind::Cancelled);

        assert_eq!(
            HostError::from_bridge_error(&json!({ "code": "password-required", "message": "pw" })).kind,
            ErrorKind::Protection
        );
        assert_eq!(
            HostError::from_bridge_error(&json!({ "code": "limit-exceeded", "message": "big" })).kind,
            ErrorKind::Budget
        );
        assert_eq!(
            HostError::from_bridge_error(&json!({ "code": "closed-session", "message": "bye" })).kind,
            ErrorKind::Closed
        );
        assert_eq!(
            HostError::from_bridge_error(&json!({ "code": "aborted", "message": "stop" })).kind,
            ErrorKind::Cancelled
        );
        assert_eq!(
            HostError::from_bridge_error(&json!({ "code": "corrupt-zip", "message": "bad" })).kind,
            ErrorKind::Input
        );
    }

    #[test]
    fn atomic_write_preserves_original_on_failure_and_blocks_input_clobber() {
        let dir = TestDir::new("atomic");
        let dest = dir.path().join("out.pdf");
        let valid_pdf = b"%PDF-1.7\n1 0 obj\n<<>>\nendobj\n%%EOF\n";
        atomic_write_bytes(None, &dest, valid_pdf, "pdf", &WriteOptions { force: false }).unwrap();
        assert_eq!(fs::read(&dest).unwrap(), valid_pdf);

        // Overwrite attempt without --force fails and preserves original.
        let err = atomic_write_bytes(None, &dest, valid_pdf, "pdf", &WriteOptions { force: false })
            .unwrap_err();
        assert_eq!(err.kind, ErrorKind::InvalidArg);

        // Overwrite with invalid bytes fails verification and preserves original.
        let err = atomic_write_bytes(None, &dest, b"NOT_A_PDF", "pdf", &WriteOptions { force: true })
            .unwrap_err();
        assert_eq!(err.kind, ErrorKind::Output);
        assert_eq!(fs::read(&dest).unwrap(), valid_pdf);

        // Ensure no leftover temp sibling files remain.
        let leftovers: Vec<_> = fs::read_dir(dir.path())
            .unwrap()
            .filter_map(Result::ok)
            .filter(|e| e.file_name().to_string_lossy().contains(".tmp"))
            .collect();
        assert!(leftovers.is_empty());

        // Reject writing back onto the input path directly.
        let err = check_output_path(Some(&dest), &dest, true).unwrap_err();
        assert_eq!(err.kind, ErrorKind::InvalidArg);
    }

    #[test]
    fn transaction_journal_roundtrip_and_mismatch_rejection() {
        let dir = TestDir::new("journal");
        let path = dir.path().join("tx.json");
        let journal = TransactionJournal {
            schema: JOURNAL_SCHEMA.to_string(),
            source_sha256: "abc123".to_string(),
            abi_version: 20,
            sdk_version: "0.0.5".to_string(),
            font_fingerprint: "ff00".to_string(),
            format: "docx".to_string(),
            batch: json!([{ "op": "replace" }]),
            status: "committed".to_string(),
            committed_revision: Some(2),
            output_sha256: Some("def456".to_string()),
        };
        journal.write_atomic(&path, false).unwrap();

        // Refuses overwriting an existing journal without force=true.
        let overwrite_err = journal.write_atomic(&path, false).unwrap_err();
        assert_eq!(overwrite_err.kind, ErrorKind::InvalidArg);

        // Allows overwriting when force=true is explicitly passed.
        journal.write_atomic(&path, true).unwrap();

        let loaded =
            TransactionJournal::load_and_verify(&path, "abc123", 20, "0.0.5", "ff00", "docx")
                .unwrap();
        assert_eq!(loaded.committed_revision, Some(2));

        assert!(TransactionJournal::load_and_verify(&path, "wrong", 20, "0.0.5", "ff00", "docx").is_err());
        assert!(TransactionJournal::load_and_verify(&path, "abc123", 21, "0.0.5", "ff00", "docx").is_err());
        assert!(TransactionJournal::load_and_verify(&path, "abc123", 20, "0.0.4", "ff00", "docx").is_err());
        assert!(TransactionJournal::load_and_verify(&path, "abc123", 20, "0.0.5", "ffff", "docx").is_err());
        assert!(TransactionJournal::load_and_verify(&path, "abc123", 20, "0.0.5", "ff00", "xlsx").is_err());
    }

    #[test]
    fn four_format_open_edit_save_reopen_roundtrip() {
        let engine = Engine::init().expect("engine init");
        assert!(engine.abi_version() > 0);
        let opts = OpenSessionOptions::default();

        // DOCX: create -> save -> reopen -> save -> verify ZIP
        let docx_bytes = create_sample_docx(&engine);
        verify_output_bytes("docx", &docx_bytes).unwrap();
        let d = engine.open_session(Format::Docx).unwrap();
        let d_open = d.open_bytes(&docx_bytes, &opts).unwrap();
        assert!(d_open.is_object());
        let d_saved = d.save_bytes(0).unwrap();
        verify_output_bytes("docx", &d_saved).unwrap();
        d.close().unwrap();

        // XLSX: create -> save -> reopen -> edit cell -> save -> reopen
        let xlsx_bytes = create_sample_xlsx(&engine);
        verify_output_bytes("xlsx", &xlsx_bytes).unwrap();
        let x = engine.open_session(Format::Xlsx).unwrap();
        let _x_open = x.open_bytes(&xlsx_bytes, &opts).unwrap();
        let x_query = x.call_json(&json!({ "operation": "queryXlsx" }), &[]).unwrap();
        let sheet_id = x_query
            .get("sheets")
            .and_then(Value::as_array)
            .and_then(|arr| arr.first())
            .and_then(|sh| sh.get("id"))
            .and_then(Value::as_str)
            .unwrap_or_else(|| panic!("first sheet id missing in queryXlsx: {x_query}"))
            .to_owned();
        x.call_json(
            &json!({
                "operation": "setXlsxCell",
                "revision": 0,
                "sheet": sheet_id,
                "address": "A1",
                "value": "HelloHost",
                "literal": true
            }),
            &[],
        )
        .expect("setXlsxCell");
        let x_saved = x.save_bytes(1).unwrap();
        verify_output_bytes("xlsx", &x_saved).unwrap();
        x.close().unwrap();
        let x2 = engine.open_session(Format::Xlsx).unwrap();
        x2.open_bytes(&x_saved, &opts).unwrap();
        x2.close().unwrap();

        // PPTX: create -> save -> reopen -> save -> verify ZIP
        let pptx_bytes = create_sample_pptx(&engine);
        verify_output_bytes("pptx", &pptx_bytes).unwrap();
        let p = engine.open_session(Format::Pptx).unwrap();
        let p_open = p.open_bytes(&pptx_bytes, &opts).unwrap();
        assert!(p_open.is_object());
        let p_saved = p.save_bytes(0).unwrap();
        verify_output_bytes("pptx", &p_saved).unwrap();
        p.close().unwrap();

        // PDF: create -> save -> reopen -> rotate page -> save -> reopen
        let pdf_bytes = create_sample_pdf(&engine);
        verify_output_bytes("pdf", &pdf_bytes).unwrap();
        let f = engine.open_session(Format::Pdf).unwrap();
        let f_open = f.open_bytes(&pdf_bytes, &opts).unwrap();
        let page_id = f_open
            .get("pages")
            .and_then(Value::as_array)
            .and_then(|arr| arr.first())
            .and_then(|pg| pg.get("id"))
            .and_then(Value::as_str)
            .expect("first pdf page id");
        f.call_json(
            &json!({
                "operation": "rotatePdfPages",
                "revision": 0,
                "pages": [page_id],
                "degrees": 90
            }),
            &[],
        )
        .expect("rotatePdfPages");
        let f_saved = f.save_bytes(1).unwrap();
        verify_output_bytes("pdf", &f_saved).unwrap();
        f.close().unwrap();
        let f2 = engine.open_session(Format::Pdf).unwrap();
        f2.open_bytes(&f_saved, &opts).unwrap();
        f2.close().unwrap();
    }

    #[test]
    fn concurrent_sessions_isolate_fonts_and_survive_sibling_drop() {
        let engine = Engine::init().expect("engine init");
        let pdf_bytes = create_sample_pdf(&engine);
        let docx_bytes = create_sample_docx(&engine);
        let font_dir = bundled_font_dir();

        let s1 = engine.open_session(Format::Pdf).unwrap();
        let s2 = engine.open_session(Format::Docx).unwrap();
        if let Some(ref dir) = font_dir {
            s1.load_font_pack(dir).unwrap();
            // Load only a single font directly into s2 with strict policy to confirm isolation.
            let reg = fs::read(dir.join("LiberationSans-Regular.ttf")).unwrap();
            s2.add_font(&reg, "isolated-s2-sans").unwrap();
            s2.set_font_policy(&protocol::SetFontPolicyRequest {
                mode: Some("strict".to_string()),
                allow_synthetic_bold: Some(false),
                allow_fallback: Some(false),
                allowed_aliases: None,
                budget: None,
            })
            .unwrap();
        }
        s1.open_bytes(&pdf_bytes, &OpenSessionOptions::default()).unwrap();
        s2.open_bytes(&docx_bytes, &OpenSessionOptions::default()).unwrap();

        let t1 = thread::spawn(move || {
            let scene = s1
                .prepare_render_scene(
                    &RenderSceneRequest {
                        target: RenderTargetSpec::Page { page: 1, rect: None },
                        transparent: false,
                        strict_fonts: false,
                        allow_hidden: false,
                        max_scene_bytes: None,
                        max_image_bytes: None,
                    },
                    None,
                    None,
                )
                .unwrap();
            let rendered = execute_flat_scene(
                &scene.scene_bytes,
                &ExecuteOptions {
                    scale: Some(0.5),
                    width: None,
                    height: None,
                    region_index: 0,
                    target: None,
                    outlines: Some(&scene.outlines),
                    images: Some(&scene.images),
                    background: RenderBackground::White,
                    limits: RenderBudgetLimits::default(),
                    output: RenderOutput::Png,
                    cancel: None,
                    tile_size: None,
                },
            )
            .unwrap();
            assert!(!rendered.bytes.is_empty());
            let saved = s1.save_bytes(0).unwrap();
            verify_output_bytes("pdf", &saved).unwrap();
            s1.close().unwrap();
            saved.len()
        });

        // Drop s2 immediately while s1 is rendering and saving concurrently.
        drop(s2);

        let pdf_len = t1.join().expect("thread 1 join");
        assert!(pdf_len > 0);
    }

    #[test]
    fn repeated_50x_open_close_cleans_up_handles() {
        let engine = Engine::init().expect("engine init");
        let pdf_bytes = create_sample_pdf(&engine);
        let opts = OpenSessionOptions::default();
        for _ in 0..50 {
            let s = engine.open_session(Format::Pdf).unwrap();
            s.open_bytes(&pdf_bytes, &opts).unwrap();
            assert!(!s.is_closed());
            s.close().unwrap();
            s.close().unwrap();
            assert!(s.is_closed());
            let err = s.call_json(&json!({ "operation": "queryPdf" }), &[]).unwrap_err();
            assert_eq!(err.kind, ErrorKind::Closed);
        }
    }

    #[test]
    fn paths_overlap_catches_normalization_symlinks_hardlinks_and_missing_outputs() {
        let dir = TestDir::new("overlap");
        let input = dir.path().join("input.docx");
        fs::write(&input, b"docx-content").unwrap();

        assert!(paths_overlap(&input, &input).unwrap());

        let sub = dir.path().join("sub");
        fs::create_dir_all(&sub).unwrap();
        let dotdot = sub.join("..").join("input.docx");
        assert!(paths_overlap(&input, &dotdot).unwrap());

        let other = dir.path().join("other.docx");
        assert!(!paths_overlap(&input, &other).unwrap());

        #[cfg(unix)]
        {
            use std::os::unix::fs::symlink;
            let sym = dir.path().join("sym.docx");
            symlink(&input, &sym).unwrap();
            assert!(paths_overlap(&input, &sym).unwrap());

            let hard = dir.path().join("hard.docx");
            fs::hard_link(&input, &hard).unwrap();
            assert!(paths_overlap(&input, &hard).unwrap());

            // Non-existent output inside a symlinked directory.
            let dir_link = dir.path().join("sub-link");
            symlink(&sub, &dir_link).unwrap();
            assert!(paths_overlap(&sub.join("future.docx"), &dir_link.join("future.docx")).unwrap());
            assert!(!paths_overlap(&sub.join("future-a.docx"), &dir_link.join("future-b.docx")).unwrap());

            // Dangling symlink pointing to a not-yet-created output.
            let missing_out = dir.path().join("pending.docx");
            let dangling_journal = dir.path().join("journal.json");
            symlink(&missing_out, &dangling_journal).unwrap();
            assert!(paths_overlap(&dangling_journal, &missing_out).unwrap());
        }
    }

    #[test]
    fn concurrent_cloned_session_outputs_never_collide() {
        let engine = Engine::init().expect("engine init");
        let docx_bytes = create_sample_docx(&engine);
        let session = engine.open_session(Format::Docx).unwrap();
        session
            .open_bytes(&docx_bytes, &OpenSessionOptions::default())
            .unwrap();

        let expected_save = session.save_bytes(0).unwrap();
        verify_output_bytes("docx", &expected_save).unwrap();
        let (_, expected_html) = session
            .call_json_take_output(
                &json!({
                    "operation": "exportDocxMarkup",
                    "revision": 0,
                    "format": "html",
                    "outputBytes": 16 * 1024 * 1024
                }),
                &[],
                "bytes",
            )
            .unwrap();
        assert!(!expected_html.is_empty());

        let dir = TestDir::new("cloned-session");
        let mut handles = Vec::new();
        for tid in 0..4usize {
            let s = session.clone();
            let exp_save = expected_save.clone();
            let exp_html = expected_html.clone();
            let stream_path = dir.path().join(format!("stream-{tid}.docx"));
            handles.push(thread::spawn(move || {
                for iter in 0..6usize {
                    let saved = s.save_bytes(0).expect("save_bytes");
                    assert!(!saved.is_empty(), "empty save on thread {tid} iter {iter}");
                    verify_output_bytes("docx", &saved).expect("valid docx zip");
                    assert_eq!(saved, exp_save, "save bytes collided on thread {tid} iter {iter}");

                    let (_, html) = s
                        .call_json_take_output(
                            &json!({
                                "operation": "exportDocxMarkup",
                                "revision": 0,
                                "format": "html",
                                "outputBytes": 16 * 1024 * 1024
                            }),
                            &[],
                            "bytes",
                        )
                        .expect("exportDocxMarkup");
                    assert_eq!(html, exp_html, "html output collided on thread {tid} iter {iter}");

                    if iter % 2 == 0 {
                        s.save_stream_to_path(
                            &stream_path,
                            0,
                            None,
                            &WriteOptions { force: true },
                        )
                        .expect("save_stream_to_path");
                        let streamed = fs::read(&stream_path).expect("read streamed");
                        assert!(!streamed.is_empty(), "empty streamed file");
                        verify_output_bytes("docx", &streamed).expect("valid streamed docx");
                        assert_eq!(streamed, exp_save);
                    } else {
                        let _ = s
                            .call_json(&json!({ "operation": "extractDocxText" }), &[])
                            .expect("extractDocxText");
                    }
                }
            }));
        }
        for h in handles {
            h.join().expect("cloned session thread join");
        }

        // Missing output slot returns an explicit error instead of empty bytes.
        let missing_slot = session
            .call_json_take_output(&json!({ "operation": "extractDocxText" }), &[], "bytes")
            .unwrap_err();
        assert_eq!(missing_slot.code, "missing-output-slot");

        session.close().unwrap();
    }

    #[test]
    fn typed_protocol_and_importer_roundtrip() {
        let engine = Engine::init().expect("engine init");
        assert_eq!(protocol::SDK_PROTOCOL_ABI, 20);

        // XLSX typed command flow + format mismatch rejection.
        let xlsx_bytes = create_sample_xlsx(&engine);
        let x = engine.open_session(Format::Xlsx).unwrap();
        x.open_bytes(&xlsx_bytes, &OpenSessionOptions::default())
            .unwrap();
        let query: protocol::XlsxQuery = x
            .execute_typed(&protocol::QueryXlsxCommand {
                request: protocol::QueryXlsxRequest {
                    sheet: None,
                    range: None,
                },
            })
            .expect("typed queryXlsx");
        let sheet_id = query.sheets.first().expect("first sheet").id.clone();
        let edited: protocol::XlsxCellEditResult = x
            .execute_typed(&protocol::SetXlsxCellCommand {
                request: protocol::SetXlsxCellRequest {
                    revision: query.revision,
                    sheet: sheet_id,
                    address: "B2".to_string(),
                    value: "=1+2".to_string(),
                    literal: false,
                },
            })
            .expect("typed setXlsxCell");
        assert_eq!(edited.revision, query.revision + 1);
        let saved_slot: protocol::SaveXlsxResult = x
            .execute_typed(&protocol::SaveXlsxCommand {
                request: protocol::SaveXlsxRequest {},
            })
            .expect("typed saveXlsx");
        let saved_bytes = x.take_output(saved_slot.bytes.0).unwrap().expect("saved xlsx bytes");
        verify_output_bytes("xlsx", &saved_bytes).unwrap();

        let mismatch = x
            .execute_typed(&protocol::ExtractDocxTextCommand {
                request: protocol::ExtractDocxTextRequest {},
            })
            .unwrap_err();
        assert_eq!(mismatch.kind, ErrorKind::InvalidArg);
        x.close().unwrap();

        // Importer convenience helper: RTF -> DOCX -> typed extractDocxText.
        let rtf = br"{\rtf1\ansi Hello Importer}";
        let imported = import_external_bytes(
            &engine,
            rtf,
            &ImportExternalOptions {
                format: Some("rtf".to_string()),
                ..ImportExternalOptions::default()
            },
        )
        .expect("import RTF");
        assert_eq!(imported.target_format, "docx");
        verify_output_bytes("docx", &imported.package_bytes).unwrap();

        let d = engine.open_session(Format::Docx).unwrap();
        d.open_bytes(&imported.package_bytes, &OpenSessionOptions::default())
            .unwrap();
        let extracted: protocol::ExtractDocxTextResult = d
            .execute_typed(&protocol::ExtractDocxTextCommand {
                request: protocol::ExtractDocxTextRequest {},
            })
            .expect("typed extractDocxText");
        assert!(extracted.text.contains("Hello Importer"));
        d.close().unwrap();
    }

    #[test]
    fn font_pack_manifest_validation_and_pull_envelope_parsing() {
        // Relative path validation rejects traversal, absolute paths, schemes, and encodings.
        assert_eq!(
            validate_manifest_rel_path("fonts/Regular.ttf", "file").unwrap(),
            "fonts/Regular.ttf"
        );
        for bad in [
            "",
            "../evil.ttf",
            "a/../b.ttf",
            "/etc/passwd",
            "file:///tmp/a.ttf",
            "http://example.com/a.ttf",
            "sub\\a.ttf",
            "a%2eb.ttf",
            "a%2fb.ttf",
        ] {
            assert!(
                validate_manifest_rel_path(bad, "file").is_err(),
                "Expected invalid path rejection for {bad:?}"
            );
        }

        // Valid v1 pack loads lazily and verifies SHA-256 on read_file/read_range.
        let dir = TestDir::new("font-pack");
        let font_bytes = b"SFNT_FAKE_PAYLOAD_0123456789";
        let sha = sha256_hex(font_bytes);
        fs::write(dir.path().join("Test.ttf"), font_bytes).unwrap();
        let manifest = json!({
            "schemaVersion": 1,
            "packId": "test-pack",
            "version": "1.0.0",
            "files": [{
                "fileId": "test-reg",
                "file": "Test.ttf",
                "bytes": font_bytes.len(),
                "format": "ttf",
                "fileSha256": sha,
            }],
            "faces": [{
                "faceId": "test-reg-0",
                "fileId": "test-reg",
                "faceIndex": 0,
                "families": ["Test Font"],
            }],
        });
        fs::write(dir.path().join("fonts.manifest.json"), manifest.to_string()).unwrap();
        let pack = load_font_pack(dir.path(), None, "local-pack", None).unwrap();
        assert_eq!(pack.source_key, "test-pack");
        assert_eq!(pack.face_count, 1);
        assert_eq!(pack.read_file("test-reg").unwrap(), font_bytes);
        assert_eq!(pack.read_range("test-reg", 5, 4).unwrap(), b"FAKE");
        assert!(pack.read_range("test-reg", font_bytes.len() as u64, 1).is_err());

        // Manifest claiming trust level is rejected.
        let mut bad_trust = manifest.clone();
        bad_trust["trust"] = Value::String("verified".to_string());
        fs::write(dir.path().join("fonts.manifest.json"), bad_trust.to_string()).unwrap();
        assert!(load_font_pack(dir.path(), None, "local-pack", None).is_err());

        // Bundled pack manifest validates when present in repo.
        if let Some(bundled) = bundled_font_dir() {
            let loaded = load_font_pack(&bundled, None, "local-pack", None).unwrap();
            assert_eq!(loaded.source_key, "bundled-core");
            assert!(loaded.face_count >= 1);
            assert!(loaded.read_file("liberationsans-regular").is_ok());
        }

        // Pull pending envelope parsing accepts pre-commit and post-commit-view.
        let pending_json = json!({
            "ok": false,
            "pending": {
                "operationId": 7,
                "commitPhase": "pre-commit",
                "catalogEpoch": 2,
                "requests": [{
                    "requestId": 1,
                    "operationId": 7,
                    "sourceKey": "bundled-core",
                    "fileId": "liberationsans-regular",
                    "sfntKey": null,
                    "offset": null,
                    "length": null,
                    "stage": "face",
                }],
            },
        });
        let env = parse_pending_envelope(&pending_json).unwrap().unwrap();
        assert_eq!(env.operation_id, 7);
        assert_eq!(env.commit_phase, FontCommitPhase::PreCommit);
        assert_eq!(env.requests.len(), 1);
        assert_eq!(parse_pending_envelope(&json!({ "ok": true, "value": {} })).unwrap(), None);
        assert!(parse_pending_envelope(&json!({ "ok": false, "pending": { "operationId": 1 } })).is_err());
    }
}
