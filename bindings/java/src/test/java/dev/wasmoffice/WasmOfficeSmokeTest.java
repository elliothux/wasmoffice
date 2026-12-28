import dev.wasmoffice.Format;
import dev.wasmoffice.ImportResult;
import dev.wasmoffice.WasmOfficeEngine;
import dev.wasmoffice.WasmOfficeException;
import dev.wasmoffice.WasmOfficeSession;
import java.nio.charset.StandardCharsets;
import java.nio.file.Path;
import java.util.Optional;

public final class WasmOfficeSmokeTest {
    public static void main(String[] args) {
        WasmOfficeEngine engine = WasmOfficeEngine.load();
        if (engine.abiVersion() != 20 || !WasmOfficeEngine.EXPECTED_SDK_VERSION.equals(engine.sdkVersion())) {
            throw new AssertionError("Unexpected ABI/SDK: " + engine.abiVersion() + " / " + engine.sdkVersion());
        }

        // DOCX create -> save -> close -> closed rejection
        WasmOfficeSession closedRef;
        try (WasmOfficeSession s = engine.openSession(Format.DOCX)) {
            closedRef = s;
            String budget = s.callJson("{\"operation\":\"budget\"}");
            if (!budget.contains("\"ok\":true")) {
                throw new AssertionError("budget failed: " + budget);
            }
            String bVal = budget.substring(budget.indexOf("\"value\":") + 8, budget.length() - 1);
            String created = s.callJson("{\"operation\":\"createDocx\",\"budget\":" + bVal + "}");
            if (!created.contains("\"ok\":true")) {
                throw new AssertionError("createDocx failed: " + created);
            }
            String saved = s.callJson("{\"operation\":\"saveDocx\"}");
            if (!saved.contains("\"ok\":true")) {
                throw new AssertionError("saveDocx failed: " + saved);
            }
            byte[] docx = s.takeOutput(0).orElseThrow();
            if (docx.length < 4 || docx[0] != 'P' || docx[1] != 'K') {
                throw new AssertionError("Invalid DOCX ZIP bytes");
            }
        }
        if (!closedRef.isClosed()) {
            throw new AssertionError("Session should be closed after try-with-resources");
        }
        try {
            closedRef.callJson("{\"operation\":\"extractDocxText\"}");
            throw new AssertionError("Expected closed-session error");
        } catch (WasmOfficeException expected) {
            if (!"closed".equals(expected.kind())) {
                throw expected;
            }
        }

        // Importer RTF -> DOCX
        try (WasmOfficeSession imp = engine.openSession(Format.IMPORTER)) {
            byte[] rtf = "{\\rtf1\\ansi Hello Java FFM}".getBytes(StandardCharsets.UTF_8);
            String resp = imp.callJson("{\"operation\":\"importBytes\",\"format\":\"rtf\",\"bytes\":0}", rtf);
            byte[] pkg = imp.takeOutput(0).orElseThrow();
            ImportResult result = new ImportResult(resp, pkg, Optional.empty());
            if (!result.responseJson().contains("\"targetFormat\":\"docx\"") || result.packageBytes().length < 4) {
                throw new AssertionError("Importer RTF failed: " + result.responseJson());
            }
        }

        System.out.println("JAVA_FFM_SMOKE_OK abi=" + engine.abiVersion() + " sdk=" + engine.sdkVersion());
    }
}
