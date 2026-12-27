package dev.wasmoffice;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.nio.charset.StandardCharsets;
import org.junit.jupiter.api.Test;

final class WasmOfficeEngineTest {
    @Test
    void loadsAndRoundTripsDocxAndImporter() {
        WasmOfficeEngine engine = WasmOfficeEngine.load();
        assertEquals(19, engine.abiVersion());
        assertEquals(WasmOfficeEngine.EXPECTED_SDK_VERSION, engine.sdkVersion());

        WasmOfficeSession closedRef;
        try (WasmOfficeSession s = engine.openSession(Format.DOCX)) {
            closedRef = s;
            String budget = s.callJson("{\"operation\":\"budget\"}");
            assertTrue(budget.contains("\"ok\":true"), budget);
            String bVal = budget.substring(budget.indexOf("\"value\":") + 8, budget.length() - 1);
            String created = s.callJson("{\"operation\":\"createDocx\",\"budget\":" + bVal + "}");
            assertTrue(created.contains("\"ok\":true"), created);
            String saved = s.callJson("{\"operation\":\"saveDocx\"}");
            assertTrue(saved.contains("\"ok\":true"), saved);
            byte[] docx = s.takeOutput(0).orElseThrow();
            assertTrue(docx.length >= 4 && docx[0] == 'P' && docx[1] == 'K');
        }
        assertTrue(closedRef.isClosed());
        WasmOfficeException ex = assertThrows(
                WasmOfficeException.class,
                () -> closedRef.callJson("{\"operation\":\"extractDocxText\"}"));
        assertEquals("closed", ex.kind());

        try (WasmOfficeSession imp = engine.openSession(Format.IMPORTER)) {
            byte[] rtf = "{\\rtf1\\ansi Hello Java JUnit}".getBytes(StandardCharsets.UTF_8);
            String resp = imp.callJson("{\"operation\":\"importBytes\",\"format\":\"rtf\",\"bytes\":0}", rtf);
            byte[] pkg = imp.takeOutput(0).orElseThrow();
            assertTrue(resp.contains("\"targetFormat\":\"docx\""), resp);
            assertTrue(pkg.length >= 4);
        }
    }
}
