use serde_json::Value;
use std::fs;
use std::path::PathBuf;
use std::process::Command;
use std::sync::atomic::{AtomicU64, Ordering};
use wasmoffice_host::{NativeFormat, NativeSession, OpenOptions};

static COUNTER: AtomicU64 = AtomicU64::new(0);

fn repo_root() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("..")
        .join("..")
        .join("..")
}

fn temp_out(ext: &str) -> PathBuf {
    let n = COUNTER.fetch_add(1, Ordering::Relaxed);
    let pid = std::process::id();
    let dir = std::env::temp_dir().join("wasmoffice-cli-tests");
    fs::create_dir_all(&dir).unwrap();
    dir.join(format!("out-{pid}-{n}.{ext}"))
}

fn cli_bin() -> &'static str {
    env!("CARGO_BIN_EXE_wasmoffice-cli")
}

#[test]
fn cli_edits_all_four_formats_and_reports_error_exit_codes() {
    let root = repo_root();
    let docx_in = root.join("internal/test-lab/fixtures/authored/basic.docx");
    let xlsx_in = root.join("internal/test-lab/fixtures/upstream/c0/c0-41.xlsx");
    let pptx_in = root.join("internal/test-lab/fixtures/upstream/c0/c0-01.pptx");
    let pdf_in = root.join("internal/test-lab/fixtures/authored/basic.pdf");

    // 1. DOCX replace
    let docx_out = temp_out("docx");
    let res = Command::new(cli_bin())
        .args([
            "docx-replace",
            docx_in.to_str().unwrap(),
            docx_out.to_str().unwrap(),
            "0",
            "CLI updated paragraph",
        ])
        .output()
        .unwrap();
    assert!(res.status.success(), "stderr={}", String::from_utf8_lossy(&res.stderr));
    let receipt: Value = serde_json::from_slice(&res.stdout).unwrap();
    assert_eq!(receipt["ok"], true);
    assert_eq!(receipt["command"], "docx-replace");
    let s = NativeSession::new(NativeFormat::Docx).unwrap();
    s.open_bytes(&fs::read(&docx_out).unwrap(), OpenOptions::default()).unwrap();
    let pid = s.paragraph_ids().unwrap()[0];
    assert_eq!(s.paragraph_text(pid).unwrap(), "CLI updated paragraph");
    s.close().unwrap();
    let _ = fs::remove_file(&docx_out);

    // 2. XLSX set-num
    let xlsx_out = temp_out("xlsx");
    let res = Command::new(cli_bin())
        .args([
            "xlsx-set-num",
            xlsx_in.to_str().unwrap(),
            xlsx_out.to_str().unwrap(),
            "0",
            "Z10",
            "123.5",
        ])
        .output()
        .unwrap();
    assert!(res.status.success(), "stderr={}", String::from_utf8_lossy(&res.stderr));
    let receipt: Value = serde_json::from_slice(&res.stdout).unwrap();
    assert_eq!(receipt["ok"], true);
    assert_eq!(receipt["command"], "xlsx-set-num");
    let s = NativeSession::new(NativeFormat::Xlsx).unwrap();
    s.open_bytes(&fs::read(&xlsx_out).unwrap(), OpenOptions::default()).unwrap();
    let sheet = s.sheet_names().unwrap()[0].clone();
    assert_eq!(
        s.get_cell(&sheet, "Z10").unwrap()["value"]["value"].as_f64(),
        Some(123.5)
    );
    s.close().unwrap();
    let _ = fs::remove_file(&xlsx_out);

    // 3. PPTX set-text (query first shapeId first)
    let pptx_probe = NativeSession::new(NativeFormat::Pptx).unwrap();
    pptx_probe
        .open_bytes(&fs::read(&pptx_in).unwrap(), OpenOptions::default())
        .unwrap();
    let shape_id = pptx_probe.slide_shapes(0).unwrap()["shapes"][0]["shapeId"]
        .as_u64()
        .unwrap();
    pptx_probe.close().unwrap();

    let pptx_out = temp_out("pptx");
    let res = Command::new(cli_bin())
        .args([
            "pptx-set-text",
            pptx_in.to_str().unwrap(),
            pptx_out.to_str().unwrap(),
            "0",
            &shape_id.to_string(),
            "CLI updated slide",
        ])
        .output()
        .unwrap();
    assert!(res.status.success(), "stderr={}", String::from_utf8_lossy(&res.stderr));
    let receipt: Value = serde_json::from_slice(&res.stdout).unwrap();
    assert_eq!(receipt["ok"], true);
    assert_eq!(receipt["command"], "pptx-set-text");
    let s = NativeSession::new(NativeFormat::Pptx).unwrap();
    s.open_bytes(&fs::read(&pptx_out).unwrap(), OpenOptions::default()).unwrap();
    let shape = s.slide_shapes(0).unwrap()["shapes"]
        .as_array()
        .unwrap()
        .iter()
        .find(|item| item["shapeId"].as_u64() == Some(shape_id))
        .cloned()
        .unwrap();
    assert_eq!(shape["paragraphs"][0], "CLI updated slide");
    s.close().unwrap();
    let _ = fs::remove_file(&pptx_out);

    // 4. PDF rotate
    let pdf_out = temp_out("pdf");
    let res = Command::new(cli_bin())
        .args([
            "pdf-rotate",
            pdf_in.to_str().unwrap(),
            pdf_out.to_str().unwrap(),
            "0",
            "90",
        ])
        .output()
        .unwrap();
    assert!(res.status.success(), "stderr={}", String::from_utf8_lossy(&res.stderr));
    let receipt: Value = serde_json::from_slice(&res.stdout).unwrap();
    assert_eq!(receipt["ok"], true);
    assert_eq!(receipt["command"], "pdf-rotate");
    let s = NativeSession::new(NativeFormat::Pdf).unwrap();
    s.open_bytes(&fs::read(&pdf_out).unwrap(), OpenOptions::default()).unwrap();
    assert_eq!(s.page_meta(0).unwrap()["effectiveRotate"].as_i64(), Some(90));
    s.close().unwrap();
    let _ = fs::remove_file(&pdf_out);

    // 5. --read-only -> PermissionDenied, exit 3, output not created
    let ro_out = temp_out("docx");
    let res = Command::new(cli_bin())
        .args([
            "--read-only",
            "docx-replace",
            docx_in.to_str().unwrap(),
            ro_out.to_str().unwrap(),
            "0",
            "blocked",
        ])
        .output()
        .unwrap();
    assert_eq!(res.status.code(), Some(3));
    let err: Value = serde_json::from_slice(&res.stderr).unwrap();
    assert_eq!(err["ok"], false);
    assert_eq!(err["error"]["code"], "PermissionDenied");
    assert!(!ro_out.exists());

    // 6. --cancel -> Cancelled, exit 4, output not created
    let cancel_out = temp_out("pdf");
    let res = Command::new(cli_bin())
        .args([
            "--cancel",
            "pdf-rotate",
            pdf_in.to_str().unwrap(),
            cancel_out.to_str().unwrap(),
            "0",
            "180",
        ])
        .output()
        .unwrap();
    assert_eq!(res.status.code(), Some(4));
    let err: Value = serde_json::from_slice(&res.stderr).unwrap();
    assert_eq!(err["ok"], false);
    assert_eq!(err["error"]["code"], "Cancelled");
    assert!(!cancel_out.exists());

    // 7. Unknown subcommand -> exit 2
    let res = Command::new(cli_bin()).arg("nope").output().unwrap();
    assert_eq!(res.status.code(), Some(2));
}
