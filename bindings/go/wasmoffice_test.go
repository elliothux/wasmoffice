package wasmoffice

import (
	"bytes"
	"encoding/json"
	"strings"
	"testing"
)

func TestInitAndABIVersion(t *testing.T) {
	if err := Init(); err != nil {
		t.Fatalf("Init failed: %v", err)
	}
	if got := ABIVersion(); got != ExpectedABIVersion {
		t.Fatalf("ABIVersion() = %d, want %d", got, ExpectedABIVersion)
	}
	if got := SDKVersion(); got != ExpectedSDKVersion {
		t.Fatalf("SDKVersion() = %q, want %q", got, ExpectedSDKVersion)
	}
}

func TestFourFormatsAndImporter(t *testing.T) {
	// DOCX create/save/reopen
	ds, err := OpenSession(FormatDocx)
	if err != nil {
		t.Fatalf("open docx: %v", err)
	}
	budget, err := Execute[json.RawMessage](ds, map[string]any{"operation": "budget"})
	if err != nil {
		t.Fatalf("docx budget: %v", err)
	}
	if _, err := ds.CallJSON(map[string]any{"operation": "createDocx", "budget": budget}); err != nil {
		t.Fatalf("createDocx: %v", err)
	}
	var saveOut struct {
		Bytes int32 `json:"bytes"`
	}
	saveOut, err = Execute[struct {
		Bytes int32 `json:"bytes"`
	}](ds, map[string]any{"operation": "saveDocx"})
	if err != nil {
		t.Fatalf("saveDocx: %v", err)
	}
	docxBytes, ok, err := ds.TakeOutput(saveOut.Bytes)
	if err != nil || !ok || !bytes.HasPrefix(docxBytes, []byte("PK\x03\x04")) {
		t.Fatalf("take docx output failed: ok=%v len=%d err=%v", ok, len(docxBytes), err)
	}
	if err := ds.Close(); err != nil {
		t.Fatalf("close docx: %v", err)
	}
	// Idempotent double close + closed-session rejection.
	if err := ds.Close(); err != nil || !ds.IsClosed() {
		t.Fatalf("double close failed: closed=%v err=%v", ds.IsClosed(), err)
	}
	if _, err := ds.CallJSON(map[string]any{"operation": "extractDocxText"}); err == nil {
		t.Fatalf("expected error calling closed session")
	}

	// Importer: RTF -> DOCX -> extractDocxText
	imp, err := OpenSession(FormatImporter)
	if err != nil {
		t.Fatalf("open importer: %v", err)
	}
	defer imp.Close()
	impRes, err := Execute[struct {
		TargetFormat string `json:"targetFormat"`
	}](imp, map[string]any{"operation": "importBytes", "format": "rtf", "bytes": 0}, []byte(`{\rtf1\ansi Hello Go}`))
	if err != nil || impRes.TargetFormat != "docx" {
		t.Fatalf("import RTF failed: %+v err=%v", impRes, err)
	}
	pkg, ok, err := imp.TakeOutput(0)
	if err != nil || !ok || !bytes.HasPrefix(pkg, []byte("PK\x03\x04")) {
		t.Fatalf("importer output slot 0 invalid: ok=%v len=%d err=%v", ok, len(pkg), err)
	}
	d2, err := OpenSession(FormatDocx)
	if err != nil {
		t.Fatalf("open docx2: %v", err)
	}
	defer d2.Close()
	b2, _ := Execute[json.RawMessage](d2, map[string]any{"operation": "budget"})
	if _, err := d2.CallJSON(map[string]any{"operation": "openDocx", "bytes": 0, "budget": b2}, pkg); err != nil {
		t.Fatalf("openDocx imported: %v", err)
	}
	txt, err := Execute[struct {
		Text string `json:"text"`
	}](d2, map[string]any{"operation": "extractDocxText"})
	if err != nil || !strings.Contains(txt.Text, "Hello Go") {
		t.Fatalf("unexpected extracted text: %q err=%v", txt.Text, err)
	}

	// XLSX with empty and multi attachments check
	xs, err := OpenSession(FormatXlsx)
	if err != nil {
		t.Fatalf("open xlsx: %v", err)
	}
	defer xs.Close()
	xb, _ := Execute[json.RawMessage](xs, map[string]any{"operation": "budget"})
	seed := make([]byte, 32)
	if _, err := xs.CallJSON(map[string]any{"operation": "createXlsx", "budget": xb, "randomSeed": 0}, seed); err != nil {
		t.Fatalf("createXlsx: %v", err)
	}
	if _, err := xs.CallJSON(map[string]any{"operation": "openXlsx", "budget": xb, "bytes": 0, "randomSeed": 1}, []byte{}, seed); err == nil {
		t.Fatalf("expected invalid input error for empty xlsx bytes")
	}

	// PPTX & PDF smoke
	for _, tc := range []struct {
		fmt   Format
		bop   string
		cop   string
		extra map[string]any
	}{
		{FormatPptx, "budget", "createPptx", nil},
		{FormatPdf, "defaultPdfBudget", "createPdf", map[string]any{"width": 612, "height": 792}},
	} {
		s, err := OpenSession(tc.fmt)
		if err != nil {
			t.Fatalf("open %s: %v", tc.fmt, err)
		}
		b, err := Execute[json.RawMessage](s, map[string]any{"operation": tc.bop})
		if err != nil {
			t.Fatalf("%s budget: %v", tc.fmt, err)
		}
		req := map[string]any{"operation": tc.cop, "budget": b}
		for k, v := range tc.extra {
			req[k] = v
		}
		if _, err := s.CallJSON(req); err != nil {
			t.Fatalf("%s create: %v", tc.fmt, err)
		}
		_ = s.Close()
	}
}
