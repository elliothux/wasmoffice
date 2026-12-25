import {
  useState,
  useSyncExternalStore,
  type FormEvent,
  type KeyboardEvent,
} from "react";
import { Command, Group } from "@wasmoffice/ui/controls";
import { downloadBytes } from "@wasmoffice/web-core/download";
import type { PanelProps } from "./context.js";

/** Read-only PDF signature inspection, verification summary, and incremental sign-as-copy UI. */
export function PdfSignaturesPanel({
  controller,
  state,
  file,
  disabled,
}: PanelProps) {
  const editor = file.editor;
  const zh = state.locale === "zh-CN";
  const sigState = useSyncExternalStore(
    (listener) => editor.signatures.subscribe(listener),
    () => editor.signatures.getState(),
  );
  const [fieldName, setFieldName] = useState("Signature1");
  const [signerName, setSignerName] = useState("");
  const [reason, setReason] = useState("");
  const [location, setLocation] = useState("");

  const report = sigState.report;
  const entries = report?.signatures ?? [];
  const activeIndex = Math.min(
    Math.max(0, sigState.activeIndex),
    Math.max(0, entries.length - 1),
  );
  const activeEntry = entries[activeIndex];
  const hasSigner = editor.signatures.hasSigner();
  const hasUnsaved = Boolean(
    state.document?.modified || report?.hasUnsavedEdits,
  );
  const forbidsChanges = entries.some(
    (entry) =>
      entry.kind === "digital-signature" &&
      entry.permissionLevel === "no-changes",
  );
  const canSign =
    state.mode === "edit" &&
    !disabled &&
    hasSigner &&
    !hasUnsaved &&
    !report?.encrypted &&
    !forbidsChanges &&
    !sigState.signing;
  const baseName = file.originalName.replace(/\.pdf$/i, "");

  const onListKeyDown = (event: KeyboardEvent<HTMLDivElement>): void => {
    if (entries.length === 0) return;
    if (event.key === "ArrowDown") {
      event.preventDefault();
      editor.signatures.setActiveIndex((activeIndex + 1) % entries.length);
    } else if (event.key === "ArrowUp") {
      event.preventDefault();
      editor.signatures.setActiveIndex(
        (activeIndex - 1 + entries.length) % entries.length,
      );
    } else if (event.key === "Home") {
      event.preventDefault();
      editor.signatures.setActiveIndex(0);
    } else if (event.key === "End") {
      event.preventDefault();
      editor.signatures.setActiveIndex(entries.length - 1);
    } else if (event.key === "Enter" && activeEntry?.pageId) {
      event.preventDefault();
      controller.run(() => editor.signatures.navigateTo(activeEntry));
    }
  };

  const onSignSubmit = (event: FormEvent<HTMLFormElement>): void => {
    event.preventDefault();
    if (!canSign) return;
    controller.run(async () => {
      const signed = await editor.signatures.signAsCopy({
        fieldName: fieldName.trim() || undefined,
        signerName: signerName.trim() || undefined,
        reason: reason.trim() || undefined,
        location: location.trim() || undefined,
        pageId: editor.snapshot.page,
      });
      downloadBytes(
        signed.output.bytes,
        "application/pdf",
        `${baseName}-signed.pdf`,
      );
    });
  };

  return (
    <Group label={zh ? "数字签名" : "Signatures"}>
      <div className="flex flex-wrap gap-1">
        <Command
          label={zh ? "检查签名" : "Inspect signatures"}
          icon="confidential-document"
          disabled={sigState.status === "loading" || sigState.signing}
          action={() => controller.run(() => editor.signatures.inspect())}
        />
        {(sigState.status === "loading" || sigState.signing) && (
          <Command
            label={zh ? "取消" : "Cancel"}
            icon="close"
            action={() => editor.signatures.cancel()}
          />
        )}
      </div>
      {sigState.error && <p role="alert">{sigState.error}</p>}
      {report && (
        <>
          <p role="status">
            {zh
              ? `文件大小：${report.fileSize} 字节 · 加密：${report.encrypted ? "是" : "否"} · 认证：${report.certified ? "是" : "否"}`
              : `File size: ${report.fileSize} bytes · Encrypted: ${report.encrypted ? "yes" : "no"} · Certified: ${report.certified ? "yes" : "no"}`}
          </p>
          {!report.verifierAvailable && (
            <p role="note">
              {zh
                ? "未配置外部验签器（PdfSignatureVerifier）。身份信任与吊销状态保持为 unknown，绝不标记为 valid。"
                : "No PdfSignatureVerifier is configured. Identity trust and revocation remain unknown and are never shown as valid."}
            </p>
          )}
          {entries.length === 0 ? (
            <p role="status">
              {zh
                ? "未发现签名域或可视签名。"
                : "No signature fields or visual marks found."}
            </p>
          ) : (
            <div
              role="listbox"
              tabIndex={0}
              aria-label={zh ? "签名列表" : "Signature entries"}
              aria-activedescendant={
                activeEntry ? `pdf-sig-${activeEntry.id}` : undefined
              }
              onKeyDown={onListKeyDown}
            >
              {entries.map((entry, idx) => (
                <div
                  key={entry.id}
                  id={`pdf-sig-${entry.id}`}
                  role="option"
                  aria-selected={idx === activeIndex}
                  onClick={() => editor.signatures.setActiveIndex(idx)}
                >
                  <div>
                    <strong>{entry.fieldName || entry.id}</strong>
                    {` [${entry.kind}]`}
                  </div>
                  <p>
                    {zh
                      ? `结构：${entry.structureStatus} · 权限：${entry.permissionLevel} · 覆盖：${entry.coveredLength}/${report.fileSize} 字节`
                      : `Structure: ${entry.structureStatus} · Permission: ${entry.permissionLevel} · Covered: ${entry.coveredLength}/${report.fileSize} bytes`}
                  </p>
                  {entry.incrementalUpdatesAfter && (
                    <p role="note">
                      {zh
                        ? `签署后存在未覆盖的增量更新（${entry.uncoveredTailBytes} 字节）。`
                        : `Incremental updates exist after signing (${entry.uncoveredTailBytes} uncovered bytes).`}
                    </p>
                  )}
                  <p>
                    {zh
                      ? `字节完整性：${entry.verification.byteIntegrity} · 身份信任：${entry.verification.identityTrust} · 吊销：${entry.verification.revocationStatus}`
                      : `Byte integrity: ${entry.verification.byteIntegrity} · Trust: ${entry.verification.identityTrust} · Revocation: ${entry.verification.revocationStatus}`}
                  </p>
                  {entry.verification.certificateSummary && (
                    <dl>
                      <div>
                        <dt>{zh ? "证书主题" : "Subject"}</dt>
                        <dd>{entry.verification.certificateSummary.subject}</dd>
                      </div>
                      <div>
                        <dt>{zh ? "颁发者" : "Issuer"}</dt>
                        <dd>{entry.verification.certificateSummary.issuer}</dd>
                      </div>
                    </dl>
                  )}
                  {(entry.reason || entry.verification.reason) && (
                    <p>{entry.verification.reason || entry.reason}</p>
                  )}
                  {entry.pageId && (
                    <button
                      type="button"
                      onClick={() =>
                        controller.run(() =>
                          editor.signatures.navigateTo(entry),
                        )
                      }
                    >
                      {zh
                        ? `定位到页面 ${entry.pageId}`
                        : `Go to page ${entry.pageId}`}
                    </button>
                  )}
                </div>
              ))}
            </div>
          )}
        </>
      )}
      {state.mode === "edit" && (
        <form onSubmit={onSignSubmit}>
          <p role="note">
            {zh
              ? "增量签署始终另存为新副本，私钥保留在宿主签名器内。"
              : "Incremental signing always exports a new copy. Private keys remain in the host signer."}
          </p>
          {!hasSigner && (
            <p role="note">
              {zh
                ? "未配置宿主签名器（PdfSigner）。"
                : "No PdfSigner is configured."}
            </p>
          )}
          {hasUnsaved && (
            <p role="alert">
              {zh
                ? "存在未保存编辑。请先另存为已验证基线文件后再进行增量签署。"
                : "Unsaved edits detected. Save a verified baseline before incremental signing."}
            </p>
          )}
          {forbidsChanges && (
            <p role="alert">
              {zh
                ? "认证权限禁止追加修改或签名。"
                : "Document certification forbids additional signatures."}
            </p>
          )}
          <label>
            {zh ? "签名域名称" : "Field name"}
            <input
              type="text"
              value={fieldName}
              disabled={!canSign}
              onChange={(event) => setFieldName(event.currentTarget.value)}
            />
          </label>
          <label>
            {zh ? "签署人" : "Signer name"}
            <input
              type="text"
              value={signerName}
              disabled={!canSign}
              onChange={(event) => setSignerName(event.currentTarget.value)}
            />
          </label>
          <label>
            {zh ? "原因" : "Reason"}
            <input
              type="text"
              value={reason}
              disabled={!canSign}
              onChange={(event) => setReason(event.currentTarget.value)}
            />
          </label>
          <label>
            {zh ? "地点" : "Location"}
            <input
              type="text"
              value={location}
              disabled={!canSign}
              onChange={(event) => setLocation(event.currentTarget.value)}
            />
          </label>
          <button type="submit" disabled={!canSign}>
            {zh ? "增量签署并导出副本" : "Sign and export copy"}
          </button>
        </form>
      )}
    </Group>
  );
}
