import { useEffect, useRef } from "react";
import { downloadBytes } from "@wasmoffice/web-core/download";
import { messages } from "@wasmoffice/ui/messages";
import type { PdfSaveRestriction } from "@wasmoffice/pdf/core";
import type { PanelProps } from "./context.js";

export function EncryptedSaveDialog({
  state,
  workspace,
  file,
  controller,
}: PanelProps) {
  const dialog = useRef<HTMLDialogElement>(null);
  useEffect(() => {
    const element = dialog.current;
    if (element && !element.open) element.showModal();
  }, []);
  const zh = state.locale === "zh-CN";
  const t = messages(state.locale);
  const save = zh ? "加密另存为" : "Save encrypted PDF";
  const restrictions: readonly [PdfSaveRestriction, string][] = [
    ["Edit", zh ? "限制内容编辑" : "Restrict content editing"],
    ["Annotate", zh ? "限制批注" : "Restrict annotations"],
    ["FillForms", zh ? "限制填写表单" : "Restrict form filling"],
    ["Assemble", zh ? "限制页面组装" : "Restrict page assembly"],
  ];
  return (
    <dialog
      ref={dialog}
      aria-label={save}
      onClose={() => workspace?.showTask()}
      className="wasmoffice-dialog"
      onKeyDown={(event) => {
        if (event.key === "Escape") event.stopPropagation();
      }}
    >
      <h2 className="wasmoffice-dialog-title">{save}</h2>
      <form
        onSubmit={(event) => {
          event.preventDefault();
          const form = event.currentTarget;
          const data = new FormData(form);
          const userPassword = data.get("userPassword");
          const ownerPassword = data.get("ownerPassword");
          if (
            typeof userPassword !== "string" ||
            typeof ownerPassword !== "string"
          )
            return;
          const denied = restrictions
            .filter(([permission]) => data.has(permission))
            .map(([permission]) => permission);
          form.reset();
          dialog.current?.close();
          controller.run(async () => {
            const output = await file.editor.operations.saveEncryptedPdf({
              userPassword,
              ownerPassword,
              restrictions: denied,
            });
            const name = file.originalName.replace(/\.pdf$/i, "");
            downloadBytes(
              output.bytes,
              "application/pdf",
              `${name}-encrypted.pdf`,
            );
            file.editor.markDownloaded(output);
          });
        }}
      >
        <label>
          {zh ? "打开密码" : "Open password"}
          <input
            name="userPassword"
            type="password"
            required
            maxLength={32}
            autoComplete="new-password"
            autoFocus
          />
        </label>
        <label>
          {zh ? "所有者密码" : "Owner password"}
          <input
            name="ownerPassword"
            type="password"
            required
            maxLength={32}
            autoComplete="new-password"
          />
        </label>
        {restrictions.map(([permission, label]) => (
          <label key={permission}>
            <input name={permission} type="checkbox" />
            {label}
          </label>
        ))}
        <div className="wasmoffice-dialog-actions">
          <button type="button" onClick={() => dialog.current?.close()}>
            {t.cancel}
          </button>
          <button type="submit">{t.saveAs}</button>
        </div>
      </form>
    </dialog>
  );
}
