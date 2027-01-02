use serde_json::Value;
use std::fs;
use std::path::PathBuf;
#[cfg(all(unix, not(target_os = "linux"), not(target_os = "macos")))]
use std::process::Command;
use std::sync::{Arc, Barrier};
use std::thread;
use wasmoffice_host::{
    ConfirmSaveOptions, NativeCancelToken, NativeFormat, NativeSession, OpenOptions, SaveOptions,
    WO_ABI_VERSION,
};
use wasmoffice_sys::{
    wo_bytes_free, wo_ctx_call_json, wo_ctx_destroy, wo_ctx_new, wo_status_t,
};

fn repo_root() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("..")
        .join("..")
        .join("..")
}

fn fixture_bytes(rel: &str) -> Vec<u8> {
    let path = repo_root().join(rel);
    fs::read(&path).unwrap_or_else(|e| panic!("failed to read fixture {}: {e}", path.display()))
}

fn current_rss_kib() -> Option<u64> {
    #[cfg(target_os = "linux")]
    {
        if let Ok(statm) = fs::read_to_string("/proc/self/statm") {
            let pages: u64 = statm.split_whitespace().nth(1)?.parse().ok()?;
            return Some(pages * 4);
        }
    }
    #[cfg(target_os = "macos")]
    {
        // Query resident size directly via Mach task_info to avoid spawning `ps`
        // (whose fork/pipe buffers perturb the process RSS being measured).
        #[repr(C)]
        struct MachTaskBasicInfo {
            virtual_size: u64,
            resident_size: u64,
            resident_size_max: u64,
            user_time: [i32; 2],
            system_time: [i32; 2],
            policy: i32,
            suspend_count: i32,
        }
        unsafe extern "C" {
            static mach_task_self_: u32;
            fn task_info(
                target_task: u32,
                flavor: i32,
                task_info_out: *mut MachTaskBasicInfo,
                task_info_out_cnt: *mut u32,
            ) -> i32;
        }
        const MACH_TASK_BASIC_INFO: i32 = 20;
        let mut info = MachTaskBasicInfo {
            virtual_size: 0,
            resident_size: 0,
            resident_size_max: 0,
            user_time: [0; 2],
            system_time: [0; 2],
            policy: 0,
            suspend_count: 0,
        };
        let mut count =
            (std::mem::size_of::<MachTaskBasicInfo>() / std::mem::size_of::<i32>()) as u32;
        let kr = unsafe { task_info(mach_task_self_, MACH_TASK_BASIC_INFO, &mut info, &mut count) };
        if kr == 0 {
            Some(info.resident_size / 1024)
        } else {
            None
        }
    }
    #[cfg(all(unix, not(target_os = "linux"), not(target_os = "macos")))]
    {
        let pid = std::process::id().to_string();
        let out = Command::new("ps")
            .args(["-o", "rss=", "-p", &pid])
            .output()
            .ok()?;
        if out.status.success() {
            let s = String::from_utf8_lossy(&out.stdout);
            return s.trim().parse::<u64>().ok();
        }
        return None;
    }
    #[cfg(not(any(target_os = "linux", target_os = "macos", unix)))]
    {
        None
    }
}

fn parse_u64_field(val: &Value, field: &str) -> u64 {
    if let Some(s) = val.get(field).and_then(|v| v.as_str()) {
        return s.parse::<u64>().expect("valid decimal u64");
    }
    val.get(field)
        .and_then(|v| v.as_u64())
        .unwrap_or_else(|| panic!("missing u64 field '{field}' in {val}"))
}

#[test]
fn abi_version_and_c_boundary_hygiene() {
    assert_eq!(NativeSession::abi_version(), WO_ABI_VERSION);
    assert!(unsafe { wo_ctx_new(0) }.is_null());
    assert!(unsafe { wo_ctx_new(5) }.is_null());
    assert!(unsafe { wo_ctx_new(-1) }.is_null());
    unsafe {
        wo_ctx_destroy(std::ptr::null_mut());
        wo_bytes_free(std::ptr::null_mut(), 0);
    }

    let session = NativeSession::new(NativeFormat::Docx).unwrap();
    // Invalid UTF-8 request must fail cleanly at the C boundary.
    let err = session.call_raw(&[0xFF, 0xFE], None).unwrap_err();
    assert_eq!(err.code, "InvalidTarget");

    // Non-zero length with NULL pointer must return WO_ERR_INVALID_ARG.
    let raw_ctx = unsafe { wo_ctx_new(NativeFormat::Docx.as_code()) };
    assert!(!raw_ctx.is_null());
    let mut j_ptr = std::ptr::null_mut();
    let mut j_len = 0usize;
    let st = unsafe {
        wo_ctx_call_json(
            raw_ctx,
            std::ptr::null(),
            4,
            std::ptr::null(),
            0,
            &mut j_ptr,
            &mut j_len,
            std::ptr::null_mut(),
            std::ptr::null_mut(),
        )
    };
    assert_eq!(st, wo_status_t::WO_ERR_INVALID_ARG);
    unsafe { wo_ctx_destroy(raw_ctx) };

    // Operations after close report ClosedSession; double close is idempotent.
    session.close().unwrap();
    assert!(session.is_closed());
    session.close().unwrap();
    let closed_err = session.paragraph_ids().unwrap_err();
    assert_eq!(closed_err.code, "ClosedSession");
}

#[test]
fn docx_roundtrip_undo_redo_and_errors() {
    let bytes = fixture_bytes("internal/test-lab/fixtures/authored/basic.docx");
    let session = NativeSession::new(NativeFormat::Docx).unwrap();
    session
        .open_bytes(
            &bytes,
            OpenOptions {
                source_version: Some(7),
                ..OpenOptions::default()
            },
        )
        .unwrap();

    let ids = session.paragraph_ids().unwrap();
    assert!(!ids.is_empty());
    let pid = ids[0];
    let original = session.paragraph_text(pid).unwrap();

    // Cancelled edit leaves content unchanged.
    let tok = NativeCancelToken::new().unwrap();
    assert!(tok.trigger("abort edit").unwrap());
    let cancel_err = session
        .replace_paragraph_text(pid, "SHOULD NOT APPLY", Some(&tok))
        .unwrap_err();
    assert_eq!(cancel_err.code, "Cancelled");
    assert_eq!(session.paragraph_text(pid).unwrap(), original);

    // Edit -> undo -> redo.
    let edited = "Native FFI DOCX updated text";
    session.replace_paragraph_text(pid, edited, None).unwrap();
    assert_eq!(session.paragraph_text(pid).unwrap(), edited);
    session.undo().unwrap();
    assert_eq!(session.paragraph_text(pid).unwrap(), original);
    session.redo().unwrap();
    assert_eq!(session.paragraph_text(pid).unwrap(), edited);

    // VersionMismatch on save.
    let ver_err = session.save(Some(999), None).unwrap_err();
    assert_eq!(ver_err.code, "VersionMismatch");

    // Save with matching source version and reopen.
    let saved = session.save(Some(7), None).unwrap();
    assert!(!saved.bytes.is_empty());
    session.close().unwrap();

    let reopened = NativeSession::new(NativeFormat::Docx).unwrap();
    reopened
        .open_bytes(&saved.bytes, OpenOptions::default())
        .unwrap();
    let reopened_ids = reopened.paragraph_ids().unwrap();
    assert_eq!(reopened.paragraph_text(reopened_ids[0]).unwrap(), edited);
    reopened.close().unwrap();

    // PermissionDenied under Read-only open.
    let ro = NativeSession::new(NativeFormat::Docx).unwrap();
    ro.open_bytes(
        &bytes,
        OpenOptions {
            permissions: Some(&["Read"]),
            ..OpenOptions::default()
        },
    )
    .unwrap();
    let ro_pid = ro.paragraph_ids().unwrap()[0];
    let perm_err = ro
        .replace_paragraph_text(ro_pid, "blocked", None)
        .unwrap_err();
    assert_eq!(perm_err.code, "PermissionDenied");
    ro.close().unwrap();
}

#[test]
fn xlsx_roundtrip_undo_redo_and_errors() {
    let bytes = fixture_bytes("internal/test-lab/fixtures/upstream/c0/c0-41.xlsx");
    let session = NativeSession::new(NativeFormat::Xlsx).unwrap();
    session
        .open_bytes(
            &bytes,
            OpenOptions {
                source_version: Some(3),
                calc_mode: Some("automatic"),
                ..OpenOptions::default()
            },
        )
        .unwrap();

    let sheets = session.sheet_names().unwrap();
    assert!(!sheets.is_empty());
    let sheet = &sheets[0];

    let tok = NativeCancelToken::new().unwrap();
    assert!(tok.cancel().unwrap());
    let cancel_err = session
        .set_cell_number(sheet, "Z1", 1.0, Some(&tok))
        .unwrap_err();
    assert_eq!(cancel_err.code, "Cancelled");

    session.set_cell_number(sheet, "Z1", 21.0, None).unwrap();
    session.set_cell_number(sheet, "Z2", 21.0, None).unwrap();
    session.set_cell_string(sheet, "Z3", "native", None).unwrap();
    session.set_cell_formula(sheet, "Z4", "=Z1+Z2", None).unwrap();
    session.recalculate().unwrap();

    let z4 = session.get_cell(sheet, "Z4").unwrap();
    assert_eq!(z4["value"]["kind"], "number");
    assert_eq!(z4["value"]["value"].as_f64(), Some(42.0));

    // Undo formula edit and redo.
    session.undo().unwrap();
    let z4_undone = session.get_cell(sheet, "Z4").unwrap();
    assert_eq!(z4_undone["value"]["kind"], "empty");
    session.redo().unwrap();
    session.recalculate().unwrap();
    let z4_redone = session.get_cell(sheet, "Z4").unwrap();
    assert_eq!(z4_redone["value"]["value"].as_f64(), Some(42.0));

    let ver_err = session.save(Some(999), None).unwrap_err();
    assert_eq!(ver_err.code, "VersionMismatch");

    let saved = session.save(Some(3), None).unwrap();
    assert!(!saved.bytes.is_empty());
    session.close().unwrap();

    let reopened = NativeSession::new(NativeFormat::Xlsx).unwrap();
    reopened
        .open_bytes(&saved.bytes, OpenOptions::default())
        .unwrap();
    assert_eq!(
        reopened.get_cell(sheet, "Z1").unwrap()["value"]["value"].as_f64(),
        Some(21.0)
    );
    assert_eq!(
        reopened.get_cell(sheet, "Z3").unwrap()["value"]["value"].as_str(),
        Some("native")
    );
    assert_eq!(
        reopened.get_cell(sheet, "Z4").unwrap()["value"]["value"].as_f64(),
        Some(42.0)
    );
    reopened.close().unwrap();

    let ro = NativeSession::new(NativeFormat::Xlsx).unwrap();
    ro.open_bytes(
        &bytes,
        OpenOptions {
            permissions: Some(&["Read"]),
            ..OpenOptions::default()
        },
    )
    .unwrap();
    let perm_err = ro.set_cell_number(sheet, "Z1", 5.0, None).unwrap_err();
    assert_eq!(perm_err.code, "PermissionDenied");
    ro.close().unwrap();
}

#[test]
fn pptx_roundtrip_undo_redo_and_errors() {
    let bytes = fixture_bytes("internal/test-lab/fixtures/upstream/c0/c0-01.pptx");
    let session = NativeSession::new(NativeFormat::Pptx).unwrap();
    session
        .open_bytes(
            &bytes,
            OpenOptions {
                source_version: Some(5),
                ..OpenOptions::default()
            },
        )
        .unwrap();

    assert!(session.slide_count().unwrap() > 0);
    let slide_info = session.slide_shapes(0).unwrap();
    let slide_id = parse_u64_field(&slide_info, "slideId");
    let shapes = slide_info["shapes"].as_array().unwrap();
    assert!(!shapes.is_empty());
    let target = shapes
        .iter()
        .find(|s| s["paragraphs"].as_array().is_some_and(|p| !p.is_empty()))
        .unwrap_or(&shapes[0]);
    let shape_id = target["shapeId"].as_u64().unwrap() as u32;
    let orig_paras: Vec<String> = target["paragraphs"]
        .as_array()
        .unwrap()
        .iter()
        .filter_map(|v| v.as_str().map(|s| s.to_owned()))
        .collect();

    let tok = NativeCancelToken::new().unwrap();
    assert!(tok.cancel().unwrap());
    let cancel_err = session
        .set_shape_text(slide_id, shape_id, &["cancelled"], Some(&tok))
        .unwrap_err();
    assert_eq!(cancel_err.code, "Cancelled");

    // Edit text -> undo -> redo.
    session
        .set_shape_text(slide_id, shape_id, &["Native PPTX headline"], None)
        .unwrap();
    let updated = session.slide_shapes(0).unwrap();
    let updated_shape = updated["shapes"]
        .as_array()
        .unwrap()
        .iter()
        .find(|s| s["shapeId"].as_u64() == Some(shape_id as u64))
        .unwrap();
    assert_eq!(updated_shape["paragraphs"][0], "Native PPTX headline");

    session.undo().unwrap();
    let undone = session.slide_shapes(0).unwrap();
    let undone_shape = undone["shapes"]
        .as_array()
        .unwrap()
        .iter()
        .find(|s| s["shapeId"].as_u64() == Some(shape_id as u64))
        .unwrap();
    let undone_paras: Vec<String> = undone_shape["paragraphs"]
        .as_array()
        .unwrap()
        .iter()
        .filter_map(|v| v.as_str().map(|s| s.to_owned()))
        .collect();
    assert_eq!(undone_paras, orig_paras);
    session.redo().unwrap();

    // Theme color + delete shape round-trip with undo.
    session.set_theme_color("accent1", 10, 20, 30, None).unwrap();
    session.undo().unwrap();
    session.delete_shape(slide_id, shape_id, None).unwrap();
    session.undo().unwrap();

    let ver_err = session.save(Some(999), None).unwrap_err();
    assert_eq!(ver_err.code, "VersionMismatch");

    let saved = session.save(Some(5), None).unwrap();
    assert!(!saved.bytes.is_empty());
    session.close().unwrap();

    let reopened = NativeSession::new(NativeFormat::Pptx).unwrap();
    reopened
        .open_bytes(&saved.bytes, OpenOptions::default())
        .unwrap();
    let reopened_shapes = reopened.slide_shapes(0).unwrap();
    let reopened_shape = reopened_shapes["shapes"]
        .as_array()
        .unwrap()
        .iter()
        .find(|s| s["shapeId"].as_u64() == Some(shape_id as u64))
        .unwrap();
    assert_eq!(reopened_shape["paragraphs"][0], "Native PPTX headline");
    reopened.close().unwrap();

    let ro = NativeSession::new(NativeFormat::Pptx).unwrap();
    ro.open_bytes(
        &bytes,
        OpenOptions {
            permissions: Some(&["Read"]),
            ..OpenOptions::default()
        },
    )
    .unwrap();
    let perm_err = ro
        .set_shape_text(slide_id, shape_id, &["blocked"], None)
        .unwrap_err();
    assert_eq!(perm_err.code, "PermissionDenied");
    ro.close().unwrap();
}

#[test]
fn pdf_roundtrip_undo_redo_and_errors() {
    let bytes = fixture_bytes("internal/test-lab/fixtures/authored/basic.pdf");
    let session = NativeSession::new(NativeFormat::Pdf).unwrap();
    session
        .open_bytes(
            &bytes,
            OpenOptions {
                source_version: Some(9),
                ..OpenOptions::default()
            },
        )
        .unwrap();

    assert!(session.page_count().unwrap() > 0);
    let sec = session.security_info().unwrap();
    assert_eq!(sec["canModifyPages"], true);
    let meta = session.page_meta(0).unwrap();
    let page_id = parse_u64_field(&meta, "pageId");
    let initial_rot = meta["effectiveRotate"].as_i64().unwrap() as i32;

    let tok = NativeCancelToken::new().unwrap();
    assert!(tok.cancel().unwrap());
    let cancel_err = session.rotate_page(page_id, 90, Some(&tok)).unwrap_err();
    assert_eq!(cancel_err.code, "Cancelled");

    let target_rot = (initial_rot + 90).rem_euclid(360);
    session.rotate_page(page_id, target_rot, None).unwrap();
    assert_eq!(
        session.page_meta(0).unwrap()["effectiveRotate"].as_i64(),
        Some(target_rot as i64)
    );
    session.undo().unwrap();
    assert_eq!(
        session.page_meta(0).unwrap()["effectiveRotate"].as_i64(),
        Some(initial_rot as i64)
    );
    session.redo().unwrap();
    session.rotate_page_by(page_id, 90, None).unwrap();
    let final_rot = (target_rot + 90).rem_euclid(360);
    assert_eq!(
        session.page_meta(0).unwrap()["effectiveRotate"].as_i64(),
        Some(final_rot as i64)
    );

    let ver_err = session.save_pdf(Some(999), false, None).unwrap_err();
    assert_eq!(ver_err.code, "VersionMismatch");

    let suffix = session.save_pdf(Some(9), true, None).unwrap();
    assert!(!suffix.bytes.is_empty());
    let saved = session.save_pdf(Some(9), false, None).unwrap();
    assert!(saved.bytes.starts_with(&bytes));
    assert_eq!(saved.bytes.len(), bytes.len() + suffix.bytes.len());
    session.close().unwrap();

    let reopened = NativeSession::new(NativeFormat::Pdf).unwrap();
    reopened
        .open_bytes(&saved.bytes, OpenOptions::default())
        .unwrap();
    assert_eq!(
        reopened.page_meta(0).unwrap()["effectiveRotate"].as_i64(),
        Some(final_rot as i64)
    );
    reopened.close().unwrap();

    let ro = NativeSession::new(NativeFormat::Pdf).unwrap();
    ro.open_bytes(
        &bytes,
        OpenOptions {
            permissions: Some(&["Read"]),
            ..OpenOptions::default()
        },
    )
    .unwrap();
    let perm_err = ro.rotate_page(page_id, 270, None).unwrap_err();
    assert_eq!(perm_err.code, "PermissionDenied");
    ro.close().unwrap();
}

#[test]
fn concurrent_eight_threads_stress() {
    let docx = Arc::new(fixture_bytes("internal/test-lab/fixtures/authored/basic.docx"));
    let xlsx = Arc::new(fixture_bytes("internal/test-lab/fixtures/upstream/c0/c0-41.xlsx"));
    let pptx = Arc::new(fixture_bytes("internal/test-lab/fixtures/upstream/c0/c0-01.pptx"));
    let pdf = Arc::new(fixture_bytes("internal/test-lab/fixtures/authored/basic.pdf"));

    let threads = 8usize;
    let iterations_per_thread = 20usize;
    let barrier = Arc::new(Barrier::new(threads));

    let rss_before = current_rss_kib();
    let handles: Vec<_> = (0..threads)
        .map(|tid| {
            let barrier = Arc::clone(&barrier);
            let docx = Arc::clone(&docx);
            let xlsx = Arc::clone(&xlsx);
            let pptx = Arc::clone(&pptx);
            let pdf = Arc::clone(&pdf);
            thread::spawn(move || {
                barrier.wait();
                for iter in 0..iterations_per_thread {
                    match (tid + iter) % 4 {
                        0 => {
                            let s = NativeSession::new(NativeFormat::Docx).unwrap();
                            s.open_bytes(&docx, OpenOptions::default()).unwrap();
                            let pid = s.paragraph_ids().unwrap()[0];
                            let tok = NativeCancelToken::new().unwrap();
                            if iter % 5 == 0 {
                                tok.cancel().unwrap();
                                assert_eq!(
                                    s.replace_paragraph_text(pid, "cancel", Some(&tok))
                                        .unwrap_err()
                                        .code,
                                    "Cancelled"
                                );
                            }
                            let text = format!("thread-{tid}-iter-{iter}");
                            s.replace_paragraph_text(pid, &text, None).unwrap();
                            let saved = s.save(None, None).unwrap();
                            assert_eq!(s.paragraph_text(pid).unwrap(), text);
                            assert!(!saved.bytes.is_empty());
                            s.close().unwrap();
                        }
                        1 => {
                            let s = NativeSession::new(NativeFormat::Xlsx).unwrap();
                            s.open_bytes(&xlsx, OpenOptions::default()).unwrap();
                            let sheet = s.sheet_names().unwrap()[0].clone();
                            let val = (tid * 100 + iter) as f64;
                            s.set_cell_number(&sheet, "Z9", val, None).unwrap();
                            assert_eq!(
                                s.get_cell(&sheet, "Z9").unwrap()["value"]["value"].as_f64(),
                                Some(val)
                            );
                            let saved = s.save(None, None).unwrap();
                            assert!(!saved.bytes.is_empty());
                            s.close().unwrap();
                        }
                        2 => {
                            let s = NativeSession::new(NativeFormat::Pptx).unwrap();
                            s.open_bytes(&pptx, OpenOptions::default()).unwrap();
                            let info = s.slide_shapes(0).unwrap();
                            let slide_id = parse_u64_field(&info, "slideId");
                            let shape_id = info["shapes"][0]["shapeId"].as_u64().unwrap() as u32;
                            let msg = format!("slide-t{tid}-i{iter}");
                            s.set_shape_text(slide_id, shape_id, &[&msg], None).unwrap();
                            let saved = s.save(None, None).unwrap();
                            assert!(!saved.bytes.is_empty());
                            s.close().unwrap();
                        }
                        _ => {
                            let s = NativeSession::new(NativeFormat::Pdf).unwrap();
                            s.open_bytes(&pdf, OpenOptions::default()).unwrap();
                            let meta = s.page_meta(0).unwrap();
                            let page_id = parse_u64_field(&meta, "pageId");
                            let deg = (((tid + iter) % 4) * 90) as i32;
                            s.rotate_page(page_id, deg, None).unwrap();
                            assert_eq!(
                                s.page_meta(0).unwrap()["effectiveRotate"].as_i64(),
                                Some(deg as i64)
                            );
                            let saved = s.save_pdf(None, false, None).unwrap();
                            assert!(!saved.bytes.is_empty());
                            s.close().unwrap();
                        }
                    }
                }
            })
        })
        .collect();

    for handle in handles {
        handle.join().expect("worker thread panicked");
    }
    let rss_after = current_rss_kib();
    eprintln!(
        "[stress] threads={threads} total_sessions={} rss_before_kib={rss_before:?} rss_after_kib={rss_after:?}",
        threads * iterations_per_thread
    );
    if let (Some(before), Some(after)) = (rss_before, rss_after) {
        let delta = after.saturating_sub(before);
        assert!(delta < 128 * 1024, "unexpected RSS growth during stress: {delta} KiB");
    }
}

#[test]
fn repeated_open_edit_close_rss_bounded() {
    let docx = fixture_bytes("internal/test-lab/fixtures/authored/basic.docx");
    let xlsx = fixture_bytes("internal/test-lab/fixtures/upstream/c0/c0-41.xlsx");
    let pptx = fixture_bytes("internal/test-lab/fixtures/upstream/c0/c0-01.pptx");
    let pdf = fixture_bytes("internal/test-lab/fixtures/authored/basic.pdf");

    // Warm all 4 formats, all 4 PDF rotation angles (0/90/180/270), and libmalloc/MoonBit
    // allocator arenas (measured plateau at ~300 cycles) before snapshotting steady-state RSS.
    for w in 0..400usize {
        match w % 4 {
            0 => {
                let s = NativeSession::new(NativeFormat::Docx).unwrap();
                s.open_bytes(&docx, OpenOptions::default()).unwrap();
                let pid = s.paragraph_ids().unwrap()[0];
                s.replace_paragraph_text(pid, &format!("cycle-{:03}", 200 + w), None)
                    .unwrap();
                let _ = s.save(None, None).unwrap();
                s.close().unwrap();
            }
            1 => {
                let s = NativeSession::new(NativeFormat::Xlsx).unwrap();
                s.open_bytes(&xlsx, OpenOptions::default()).unwrap();
                let sheet = s.sheet_names().unwrap()[0].clone();
                s.set_cell_number(&sheet, "Z5", (200 + w) as f64, None).unwrap();
                let _ = s.save(None, None).unwrap();
                s.close().unwrap();
            }
            2 => {
                let s = NativeSession::new(NativeFormat::Pptx).unwrap();
                s.open_bytes(&pptx, OpenOptions::default()).unwrap();
                let info = s.slide_shapes(0).unwrap();
                let slide_id = parse_u64_field(&info, "slideId");
                let shape_id = info["shapes"][0]["shapeId"].as_u64().unwrap() as u32;
                s.set_shape_text(
                    slide_id,
                    shape_id,
                    &[&format!("cycle-{:03}", 200 + w)],
                    None,
                )
                .unwrap();
                let _ = s.save(None, None).unwrap();
                s.close().unwrap();
            }
            _ => {
                let s = NativeSession::new(NativeFormat::Pdf).unwrap();
                s.open_bytes(&pdf, OpenOptions::default()).unwrap();
                let meta = s.page_meta(0).unwrap();
                let page_id = parse_u64_field(&meta, "pageId");
                s.rotate_page(page_id, (((w / 4) % 4) * 90) as i32, None)
                    .unwrap();
                let _ = s.save_pdf(None, false, None).unwrap();
                s.close().unwrap();
            }
        }
    }

    let rss_warmup = current_rss_kib();
    for i in 0..200usize {
        match i % 4 {
            0 => {
                let s = NativeSession::new(NativeFormat::Docx).unwrap();
                s.open_bytes(&docx, OpenOptions::default()).unwrap();
                let pid = s.paragraph_ids().unwrap()[0];
                s.replace_paragraph_text(pid, &format!("cycle-{i:03}"), None)
                    .unwrap();
                let _ = s.save(None, None).unwrap();
                s.close().unwrap();
            }
            1 => {
                let s = NativeSession::new(NativeFormat::Xlsx).unwrap();
                s.open_bytes(&xlsx, OpenOptions::default()).unwrap();
                let sheet = s.sheet_names().unwrap()[0].clone();
                s.set_cell_number(&sheet, "Z5", i as f64, None).unwrap();
                let _ = s.save(None, None).unwrap();
                s.close().unwrap();
            }
            2 => {
                let s = NativeSession::new(NativeFormat::Pptx).unwrap();
                s.open_bytes(&pptx, OpenOptions::default()).unwrap();
                let info = s.slide_shapes(0).unwrap();
                let slide_id = parse_u64_field(&info, "slideId");
                let shape_id = info["shapes"][0]["shapeId"].as_u64().unwrap() as u32;
                s.set_shape_text(slide_id, shape_id, &[&format!("cycle-{i:03}")], None)
                    .unwrap();
                let _ = s.save(None, None).unwrap();
                s.close().unwrap();
            }
            _ => {
                let s = NativeSession::new(NativeFormat::Pdf).unwrap();
                s.open_bytes(&pdf, OpenOptions::default()).unwrap();
                let meta = s.page_meta(0).unwrap();
                let page_id = parse_u64_field(&meta, "pageId");
                s.rotate_page(page_id, (((i / 4) % 4) * 90) as i32, None)
                    .unwrap();
                let _ = s.save_pdf(None, false, None).unwrap();
                s.close().unwrap();
            }
        }
    }
    let rss_final = current_rss_kib();
    eprintln!(
        "[rss] iterations=200 rss_warmup_kib={rss_warmup:?} rss_final_kib={rss_final:?}"
    );
    if let (Some(warmup), Some(final_rss)) = (rss_warmup, rss_final) {
        let growth = final_rss.saturating_sub(warmup);
        assert!(
            growth < 64 * 1024,
            "RSS grew too much across 200 cycles: warmup={warmup} KiB final={final_rss} KiB delta={growth} KiB"
        );
    }
}

#[test]
fn g02_save_receipt_lifecycle_seventy_saves_and_corruption_error() {
    let cases = [
        (
            NativeFormat::Docx,
            "internal/test-lab/fixtures/authored/basic.docx",
        ),
        (
            NativeFormat::Xlsx,
            "internal/test-lab/fixtures/upstream/c0/c0-41.xlsx",
        ),
        (
            NativeFormat::Pptx,
            "internal/test-lab/fixtures/upstream/c0/c0-01.pptx",
        ),
        (
            NativeFormat::Pdf,
            "internal/test-lab/fixtures/authored/basic.pdf",
        ),
    ];

    let garbage = [0u8, 1, 2, 3, 4, 5];
    for (fmt, path) in cases {
        // Corrupt bytes must structurally map to Corruption (zero substring guessing).
        let bad = NativeSession::new(fmt).unwrap();
        let bad_err = bad.open_bytes(&garbage, OpenOptions::default()).unwrap_err();
        assert_eq!(bad_err.code, "Corruption", "format={fmt:?}");
        bad.close().unwrap();

        let bytes = fixture_bytes(path);
        let s = NativeSession::new(fmt).unwrap();
        s.open_bytes(&bytes, OpenOptions::default()).unwrap();

        match fmt {
            NativeFormat::Docx => {
                let pid = s.paragraph_ids().unwrap()[0];
                s.replace_paragraph_text(pid, "g02-edit-1", None).unwrap();
            }
            NativeFormat::Xlsx => {
                let sheet = s.sheet_names().unwrap()[0].clone();
                s.set_cell_string(&sheet, "Z1", "g02-edit-1", None).unwrap();
            }
            NativeFormat::Pptx => {
                let info = s.slide_shapes(0).unwrap();
                let slide_id = parse_u64_field(&info, "slideId");
                let shape_id = info["shapes"][0]["shapeId"].as_u64().unwrap() as u32;
                s.set_shape_text(slide_id, shape_id, &["g02-edit-1"], None)
                    .unwrap();
            }
            NativeFormat::Pdf => {
                let meta = s.page_meta(0).unwrap();
                let page_id = parse_u64_field(&meta, "pageId");
                s.rotate_page(page_id, 90, None).unwrap();
            }
        }

        // 70 consecutive default copy saves must auto-settle without hitting pending limit 64.
        for _ in 0..70 {
            let out = s.save(None, None).unwrap();
            assert_eq!(out.meta["target"], "copy");
            assert!(!out.bytes.is_empty());
        }
        assert_eq!(s.save_status().unwrap()["pendingCount"], 0);
        assert!(s.is_dirty().unwrap());

        let v1 = s.begin_save(SaveOptions::default()).unwrap();
        let v1_receipt = parse_u64_field(&v1.meta, "receiptId");
        assert_eq!(s.save_status().unwrap()["pendingCount"], 1);

        // Apply a second edit while V1 is in flight -> confirming V1 leaves doc dirty.
        match fmt {
            NativeFormat::Docx => {
                let pid = s.paragraph_ids().unwrap()[0];
                s.replace_paragraph_text(pid, "g02-edit-2", None).unwrap();
            }
            NativeFormat::Xlsx => {
                let sheet = s.sheet_names().unwrap()[0].clone();
                s.set_cell_string(&sheet, "Z1", "g02-edit-2", None).unwrap();
            }
            NativeFormat::Pptx => {
                let info = s.slide_shapes(0).unwrap();
                let slide_id = parse_u64_field(&info, "slideId");
                let shape_id = info["shapes"][0]["shapeId"].as_u64().unwrap() as u32;
                s.set_shape_text(slide_id, shape_id, &["g02-edit-2"], None)
                    .unwrap();
            }
            NativeFormat::Pdf => {
                let meta = s.page_meta(0).unwrap();
                let page_id = parse_u64_field(&meta, "pageId");
                s.rotate_page(page_id, 180, None).unwrap();
            }
        }
        let ack1 = s
            .confirm_save(ConfirmSaveOptions {
                receipt_id: v1_receipt,
                outcome: "confirmed",
                reason: None,
                bytes_written: None,
                total_bytes: None,
                target: None,
                target_id: None,
                request_version: None,
                content_hash: None,
                doc_id: None,
                source_id: None,
            })
            .unwrap();
        assert_eq!(ack1["status"], "stillDirty");
        assert!(s.is_dirty().unwrap());

        let v2 = s.begin_save(SaveOptions::default()).unwrap();
        let v2_receipt = parse_u64_field(&v2.meta, "receiptId");
        let v2_req_ver = parse_u64_field(&v2.meta, "requestVersion");
        let ack2 = s
            .confirm_save(ConfirmSaveOptions {
                receipt_id: v2_receipt,
                outcome: "confirmed",
                reason: None,
                bytes_written: None,
                total_bytes: None,
                target: None,
                target_id: None,
                request_version: None,
                content_hash: None,
                doc_id: None,
                source_id: None,
            })
            .unwrap();
        assert_eq!(ack2["status"], "dirtyCleared");
        assert!(!s.is_dirty().unwrap());
        assert_eq!(s.saved_version().unwrap(), Some(v2_req_ver));

        let v3 = s.begin_save(SaveOptions::default()).unwrap();
        let v3_receipt = parse_u64_field(&v3.meta, "receiptId");
        let cancel = s.cancel_save(v3_receipt).unwrap();
        assert_eq!(cancel["cancelled"], true);
        assert_eq!(s.save_status().unwrap()["pendingCount"], 0);

        s.close().unwrap();
    }
}
