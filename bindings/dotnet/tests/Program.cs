using System.Text;
using Wasmoffice;

var engine = WasmofficeEngine.LoadFromEnv();
if (engine.AbiVersion != WasmofficeEngine.ExpectedAbiVersion || engine.SdkVersion != WasmofficeEngine.ExpectedSdkVersion)
{
    throw new Exception($"Unexpected ABI/SDK: {engine.AbiVersion} / {engine.SdkVersion}");
}

WasmofficeSession closedRef;
using (var session = engine.OpenSession(WasmofficeFormat.Docx))
{
    closedRef = session;
    string budget = session.CallJson("{\"operation\":\"budget\"}");
    if (!budget.Contains("\"ok\":true", StringComparison.Ordinal))
    {
        throw new Exception($"budget failed: {budget}");
    }
    int idx = budget.IndexOf("\"value\":", StringComparison.Ordinal) + 8;
    string bVal = budget[idx..^1];
    string created = session.CallJson($"{{\"operation\":\"createDocx\",\"budget\":{bVal}}}");
    if (!created.Contains("\"ok\":true", StringComparison.Ordinal))
    {
        throw new Exception($"createDocx failed: {created}");
    }
    string saved = session.CallJson("{\"operation\":\"saveDocx\"}");
    if (!saved.Contains("\"ok\":true", StringComparison.Ordinal))
    {
        throw new Exception($"saveDocx failed: {saved}");
    }
    byte[] docx = session.TakeOutput(0) ?? throw new Exception("Missing DOCX output bytes");
    if (docx.Length < 4 || docx[0] != (byte)'P' || docx[1] != (byte)'K')
    {
        throw new Exception("Invalid DOCX ZIP signature");
    }
}

if (!closedRef.IsClosed)
{
    throw new Exception("Session should be closed after Dispose()");
}
try
{
    closedRef.CallJson("{\"operation\":\"extractDocxText\"}");
    throw new Exception("Expected closed-session error");
}
catch (WasmofficeException ex) when (ex.Kind == "closed")
{
    // Expected.
}

using (var imp = engine.OpenSession(WasmofficeFormat.Importer))
{
    byte[] rtf = Encoding.UTF8.GetBytes("{\\rtf1\\ansi Hello Dotnet}");
    string resp = imp.CallJson("{\"operation\":\"importBytes\",\"format\":\"rtf\",\"bytes\":0}", rtf);
    byte[] pkg = imp.TakeOutput(0) ?? throw new Exception("Missing importer package bytes");
    if (!resp.Contains("\"targetFormat\":\"docx\"", StringComparison.Ordinal) || pkg.Length < 4)
    {
        throw new Exception($"Importer failed: {resp}");
    }
}

Console.WriteLine($"DOTNET_SMOKE_OK abi={engine.AbiVersion} sdk={engine.SdkVersion}");
