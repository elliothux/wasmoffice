import { useEffect, useRef, useState } from "react";
import type { DelimitedOptions } from "@open-document/ui/types";
import type { EditorOptions, MountedEditor } from "./formats.js";
import { previewErrorMessage } from "./formats.js";
import { EditorHost } from "./editor-host.js";
import { previewResources } from "./resources.js";
import {
  AccentIcon,
  type AccentIconName,
} from "@open-document/ui/accent-icons";

const formats: readonly (readonly [string, AccentIconName])[] = [
  ["docx", "file-text"],
  ["xlsx", "file-spreadsheet"],
  ["pptx", "presentation"],
  ["pdf", "file"],
];

const previewCommentAuthor = { name: "预览用户", initials: "预" } as const;

export function App() {
  const input = useRef<HTMLInputElement>(null);
  const [options, setOptions] = useState<EditorOptions>();
  const [editor, setEditor] = useState<MountedEditor>();
  const [error, setError] = useState("");
  const [loading, setLoading] = useState(false);
  const [dragging, setDragging] = useState(false);
  const [pendingDelimited, setPendingDelimited] = useState<File>();
  const [delimitedOptions, setDelimitedOptions] = useState<DelimitedOptions>({
    numbers: false,
    dates: false,
    formulas: false,
  });

  useEffect(() => {
    if (!editor) return;
    return editor.subscribe(() => {
      if (editor.getSnapshot().closed) {
        setOptions(undefined);
        setEditor(undefined);
        setError("");
      }
    });
  }, [editor]);

  useEffect(() => {
    if (!pendingDelimited) return;
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key !== "Escape" || event.isComposing) return;
      event.preventDefault();
      setPendingDelimited(undefined);
    };
    window.addEventListener("keydown", onKeyDown, true);
    return () => window.removeEventListener("keydown", onKeyDown, true);
  }, [pendingDelimited]);

  useEffect(() => {
    if (!editor || !import.meta.env.DEV) return;
    const abort = new AbortController();
    void import("@open-document/devtools")
      .then(({ setupDevTools }) => {
        if (abort.signal.aborted) return;
        const dispose = setupDevTools(editor);
        abort.signal.addEventListener("abort", dispose, { once: true });
      })
      .catch((error) => {
        if (!abort.signal.aborted) setError(String(error));
      });
    return () => abort.abort();
  }, [editor]);

  function chooseFile() {
    input.current?.click();
  }

  function requestOpen(file: File) {
    if (loading) return;
    const extension = file.name.split(".").at(-1)?.toLowerCase();
    if (extension === "csv" || extension === "tsv") {
      setError("");
      setDelimitedOptions({ numbers: false, dates: false, formulas: false });
      setPendingDelimited(file);
      return;
    }
    void open(file);
  }

  async function open(file: File, delimited?: DelimitedOptions) {
    if (loading) return;
    setLoading(true);
    setError("");
    const extension = file.name.split(".").at(-1)?.toLowerCase();
    const format =
      extension === "csv" || extension === "tsv" ? "xlsx" : extension;
    try {
      if (
        format !== "docx" &&
        format !== "xlsx" &&
        format !== "pptx" &&
        format !== "pdf"
      )
        throw new Error("请选择 DOCX、XLSX、CSV、TSV、PPTX 或 PDF");
      const limitMiB = extension === "csv" || extension === "tsv" ? 4 : 32;
      if (
        format !== "pptx" &&
        format !== "pdf" &&
        file.size > limitMiB * 1024 ** 2
      )
        throw new Error(
          `${extension?.toUpperCase()} 文件大小不能超过 ${limitMiB} MiB。`,
        );
      const source =
        format === "pptx" || format === "pdf"
          ? ({ format, document: file } as const)
          : ({
              format,
              document: {
                name: file.name,
                bytes: new Uint8Array(await file.arrayBuffer()),
                ...(delimited ? { delimited } : {}),
              },
            } as const);
      if (editor?.format === format) {
        await editor.open(source.document).catch(() => false);
        return;
      }
      const resources = await previewResources(format);
      if (editor && !(await editor.close())) return;
      setOptions({
        ...source,
        resources,
        locale: "zh-CN",
        commentAuthor: previewCommentAuthor,
        onOpen: chooseFile,
      });
    } catch (error) {
      setError(await previewErrorMessage(format, error));
    } finally {
      setLoading(false);
    }
  }

  const opening = loading || (!!options && !editor && !error);
  return (
    <main>
      <input
        ref={input}
        id="document"
        type="file"
        hidden
        accept=".docx,.xlsx,.csv,.tsv,.pptx,.pdf"
        onChange={(event) => {
          const file = event.currentTarget.files?.[0];
          event.currentTarget.value = "";
          if (file) requestOpen(file);
        }}
      />
      {options && (
        <EditorHost options={options} onReady={setEditor} onError={setError} />
      )}
      {!editor && (
        <div
          className="empty"
          data-dragging={dragging || undefined}
          onDragOver={(event) => {
            event.preventDefault();
            setDragging(true);
          }}
          onDragLeave={() => setDragging(false)}
          onDrop={(event) => {
            event.preventDefault();
            setDragging(false);
            const file = event.dataTransfer.files[0];
            if (file) requestOpen(file);
          }}
        >
          <section className="empty-card">
            <div className="empty-mark" aria-hidden="true">
              {dragging ? (
                <span data-kind="upload">
                  <AccentIcon name="cloud-upload" />
                </span>
              ) : (
                formats.map(([kind, icon]) => (
                  <span key={kind} data-kind={kind}>
                    <AccentIcon name={icon} />
                  </span>
                ))
              )}
            </div>
            <h1>Open Document</h1>
            <p>拖入文件，或从本地选择一个文档开始编辑。</p>
            <button type="button" disabled={opening} onClick={chooseFile}>
              {opening ? "正在打开…" : "打开文件"}
            </button>
            <ul aria-label="支持的格式" translate="no" className="notranslate">
              {["DOCX", "XLSX", "CSV", "TSV", "PPTX", "PDF"].map((format) => (
                <li key={format}>{format}</li>
              ))}
            </ul>
          </section>
        </div>
      )}
      {pendingDelimited && (
        <div
          className="import-backdrop"
          onClick={(event) => {
            if (event.target === event.currentTarget)
              setPendingDelimited(undefined);
          }}
        >
          <form
            className="import-dialog"
            role="dialog"
            aria-modal="true"
            aria-label="导入分隔文本"
            onSubmit={(event) => {
              event.preventDefault();
              const file = pendingDelimited;
              const chosen = { ...delimitedOptions };
              setPendingDelimited(undefined);
              void open(file, chosen);
            }}
          >
            <h2>导入分隔文本</h2>
            <p className="import-notice">
              默认所有单元格按文本导入，避免公式或日期自动转换。
            </p>
            <p className="import-name">{pendingDelimited.name}</p>
            <label>
              <input
                type="checkbox"
                checked={!!delimitedOptions.numbers}
                onChange={(event) =>
                  setDelimitedOptions({
                    ...delimitedOptions,
                    numbers: event.currentTarget.checked,
                  })
                }
              />
              识别数字
            </label>
            <label>
              <input
                type="checkbox"
                checked={!!delimitedOptions.dates}
                onChange={(event) =>
                  setDelimitedOptions({
                    ...delimitedOptions,
                    dates: event.currentTarget.checked,
                  })
                }
              />
              识别日期
            </label>
            <label>
              <input
                type="checkbox"
                checked={!!delimitedOptions.formulas}
                onChange={(event) =>
                  setDelimitedOptions({
                    ...delimitedOptions,
                    formulas: event.currentTarget.checked,
                  })
                }
              />
              识别公式
            </label>
            <div className="import-actions">
              <button
                type="button"
                onClick={() => setPendingDelimited(undefined)}
              >
                取消
              </button>
              <button type="submit" className="primary">
                导入
              </button>
            </div>
          </form>
        </div>
      )}
      {error && (
        <div className="error">
          <span role="alert">{error}</span>
          <button
            type="button"
            className="error-dismiss"
            aria-label="关闭提示"
            onClick={() => setError("")}
          >
            ×
          </button>
        </div>
      )}
    </main>
  );
}
