import { useState } from "react";
import type { ExampleSourceFile } from "../../data/examples";
import type { UiMessages } from "../../i18n/ui";
import { CodeBlock } from "../code/CodeBlock";
import { CheckIcon, CopyIcon, DownloadIcon, FileIcon } from "../icons";

interface SourceCodeViewerProps {
  files: readonly ExampleSourceFile[];
  labels: UiMessages["sourceCodeViewer"];
  height?: number | string;
}

function downloadText(filename: string, content: string): void {
  const blob = new Blob([content], { type: "text/plain;charset=utf-8" });
  const url = URL.createObjectURL(blob);
  const a = document.createElement("a");
  a.href = url;
  a.download = filename;
  document.body.appendChild(a);
  a.click();
  a.remove();
  window.setTimeout(() => URL.revokeObjectURL(url), 1000);
}

export function SourceCodeViewer({
  files,
  labels,
  height = "100%",
}: SourceCodeViewerProps) {
  const [activePath, setActivePath] = useState(files[0]?.path ?? "");
  const [copied, setCopied] = useState(false);

  const activeFile = files.find((f) => f.path === activePath) ?? files[0];
  if (!activeFile) return null;

  const handleCopy = () => {
    void navigator.clipboard.writeText(activeFile.content).then(() => {
      setCopied(true);
      window.setTimeout(() => setCopied(false), 1800);
    });
  };

  const handleDownloadAll = () => {
    const bundle = files
      .map((f) => `// ===== ${f.path} =====\n${f.content}`)
      .join("\n\n");
    downloadText("wasmoffice-example-source.txt", bundle);
  };

  return (
    <div
      className="flex flex-col overflow-hidden bg-[#040c0a] min-[768px]:flex-row"
      style={{ height: typeof height === "number" ? `${height}px` : height }}
    >
      {/* Left IDE File Tree */}
      <aside className="flex shrink-0 flex-row gap-1 overflow-x-auto border-b border-[#f4f7f514] bg-[#030d0a] p-2.5 min-[768px]:w-[228px] min-[768px]:flex-col min-[768px]:border-r min-[768px]:border-b-0">
        {files.map((file) => {
          const selected = file.path === activeFile.path;
          return (
            <button
              key={file.path}
              type="button"
              onClick={() => setActivePath(file.path)}
              className={`inline-flex shrink-0 cursor-pointer items-center gap-2 rounded-[7px] px-2.5 py-2 text-left font-mono text-[12px] transition-colors ${
                selected
                  ? "bg-[#09bc8a24] text-[#69ecbf]"
                  : "text-[#f4f7f58f] hover:bg-[#f4f7f508] hover:text-[#f4f7f5]"
              }`}
            >
              <FileIcon className="h-3.5 w-3.5 shrink-0 opacity-75" />
              <span className="truncate">{file.path}</span>
            </button>
          );
        })}
      </aside>

      {/* Right Code Editor Pane */}
      <div className="flex min-h-0 min-w-0 flex-1 flex-col">
        <div className="flex h-[40px] shrink-0 items-center justify-between gap-2 border-b border-[#f4f7f512] bg-[#04120e] px-4">
          <span className="truncate font-mono text-[12px] text-[#f4f7f5b8]">
            {activeFile.path}
          </span>
          <div className="flex shrink-0 items-center gap-1.5">
            <button
              type="button"
              onClick={handleCopy}
              className="inline-flex h-[26px] cursor-pointer items-center gap-1.5 rounded-full border border-[#f4f7f51a] px-2.5 text-[11px] text-[#f4f7f5c4] transition-colors hover:border-[#69ecbf4d] hover:text-[#69ecbf]"
            >
              {copied ? (
                <CheckIcon className="h-3 w-3 text-[#69ecbf]" />
              ) : (
                <CopyIcon className="h-3 w-3" />
              )}
              <span>{copied ? labels.copied : labels.copy}</span>
            </button>
            <button
              type="button"
              onClick={() =>
                downloadText(
                  activeFile.path.split("/").at(-1) ?? "example.txt",
                  activeFile.content,
                )
              }
              className="inline-flex h-[26px] cursor-pointer items-center gap-1 rounded-full border border-[#f4f7f51a] px-2.5 text-[11px] text-[#f4f7f5c4] transition-colors hover:border-[#69ecbf4d] hover:text-[#69ecbf]"
            >
              <DownloadIcon className="h-3 w-3" />
              <span>{labels.downloadFile}</span>
            </button>
            <button
              type="button"
              onClick={handleDownloadAll}
              className="hidden h-[26px] cursor-pointer items-center gap-1 rounded-full border border-[#69ecbf3d] bg-[#09bc8a1c] px-2.5 text-[11px] text-[#69ecbf] transition-colors hover:bg-[#09bc8a2e] min-[520px]:inline-flex"
            >
              <DownloadIcon className="h-3 w-3" />
              <span>{labels.downloadAll}</span>
            </button>
          </div>
        </div>
        <div className="min-h-0 flex-1 overflow-auto bg-[#020806] p-5">
          <CodeBlock
            code={activeFile.content}
            language={activeFile.language}
            showLineNumbers
          />
        </div>
      </div>
    </div>
  );
}
