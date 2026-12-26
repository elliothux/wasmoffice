import { useEffect, useState, useSyncExternalStore } from "react";
import { Command, Group } from "@wasmoffice/ui/controls";
import { downloadBytes } from "@wasmoffice/web-core/download";
import type { PanelProps } from "./context.js";

/** Selected-page OCR layer management and explicit searchable PDF copy export. */
export function PdfOcrPanel({ controller, state, file, disabled }: PanelProps) {
  const editor = file.editor;
  const zh = state.locale === "zh-CN";
  const ocr = useSyncExternalStore(
    (listener) => editor.ocr.subscribe(listener),
    () => editor.ocr.getState(),
  );
  const pages = editor.snapshot.pages;
  const activePageId = editor.snapshot.page;
  const [selectedIds, setSelectedIds] = useState<string[]>(() =>
    activePageId ? [activePageId] : [],
  );
  const [language, setLanguage] = useState("und");

  useEffect(() => {
    setSelectedIds(activePageId ? [activePageId] : []);
  }, [state.document?.documentId]);

  const togglePage = (pageId: string): void => {
    setSelectedIds((prev) =>
      prev.includes(pageId)
        ? prev.filter((id) => id !== pageId)
        : [...prev, pageId],
    );
  };

  const hasProvider = editor.ocr.hasProvider();
  const baseName = file.originalName.replace(/\.pdf$/i, "");

  return (
    <Group label={zh ? "OCR 文本层" : "OCR text layer"}>
      <p role="note">
        {zh
          ? "仅将明确勾选的页面发送给 OCR 服务。导出副本不会修改原文件或保存点。"
          : "Only explicitly checked pages are sent to the OCR provider. Exporting a searchable copy never modifies the source file or savepoint."}
      </p>
      {!hasProvider && (
        <p role="note">
          {zh
            ? "未配置 OCR 服务（OcrProvider）。宿主注入后可识别选中页面。"
            : "No OcrProvider is configured. Inject one from the host to recognize selected pages."}
        </p>
      )}
      <fieldset disabled={disabled || ocr.status === "loading"}>
        <legend>{zh ? "选择页面" : "Select pages"}</legend>
        {pages.map((page, index) => (
          <label key={page.id}>
            <input
              type="checkbox"
              checked={selectedIds.includes(page.id)}
              onChange={() => togglePage(page.id)}
            />
            {zh ? `第 ${index + 1} 页` : `Page ${index + 1}`}
            {` (${page.id})`}
          </label>
        ))}
      </fieldset>
      <label>
        {zh ? "语言标签" : "Language"}
        <input
          type="text"
          value={language}
          disabled={disabled || ocr.status === "loading"}
          onChange={(event) => setLanguage(event.currentTarget.value)}
        />
      </label>
      <div className="flex flex-wrap gap-1">
        <Command
          label={zh ? "识别所选页面" : "Run OCR on selected pages"}
          icon="sparkles"
          disabled={
            disabled ||
            !hasProvider ||
            selectedIds.length === 0 ||
            ocr.status === "loading"
          }
          action={() =>
            controller.run(() =>
              editor.ocr.runOnPages(selectedIds, {
                language: language.trim() || "und",
              }),
            )
          }
        />
        {ocr.status === "loading" && (
          <Command
            label={zh ? "取消" : "Cancel"}
            icon="close"
            action={() => editor.ocr.cancel()}
          />
        )}
        <Command
          label={zh ? "清除 OCR 层" : "Clear OCR layer"}
          icon="trash"
          disabled={disabled || ocr.status === "loading"}
          action={() => controller.run(() => editor.ocr.clear())}
        />
        <Command
          label={zh ? "导出可搜索 PDF 副本" : "Export searchable PDF copy"}
          icon="download"
          disabled={disabled || ocr.status === "loading"}
          action={() =>
            controller.run(async () => {
              const result = await editor.ocr.exportSearchablePdf();
              downloadBytes(
                result.output.bytes,
                "application/pdf",
                `${baseName}-searchable.pdf`,
              );
            })
          }
        />
      </div>
      {ocr.error && <p role="alert">{ocr.error}</p>}
      {ocr.status === "ready" && !ocr.error && (
        <p role="status">
          {zh
            ? `已接受 ${ocr.acceptedCount} 项，去重 ${ocr.droppedDuplicates} 项，会话总计 ${ocr.totalItems} 项。`
            : `Accepted ${ocr.acceptedCount}, deduplicated ${ocr.droppedDuplicates}, session total ${ocr.totalItems}.`}
        </p>
      )}
      {ocr.lastWarnings.length > 0 && (
        <ul>
          {ocr.lastWarnings.map((warning) => (
            <li key={warning}>{warning}</li>
          ))}
        </ul>
      )}
    </Group>
  );
}
