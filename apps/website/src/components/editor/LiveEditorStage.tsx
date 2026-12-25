import { staticAssets } from "@wasmoffice/wasm/assets";
import { sdkVersion } from "@wasmoffice/wasm/engine-source";
import { useEffect, useRef, useState } from "react";
import type {
  CommonOptions,
  EditorMode,
  EditorSlotContext,
  SavedDocument,
  Theme,
} from "@wasmoffice/ui/types";
import { editorLocaleFor, type Locale } from "../../i18n/config";
import type { FormatId } from "../../i18n/types";
import { getUiMessages, type UiMessages } from "../../i18n/ui";

export type DemoSource =
  | { readonly kind: "url"; readonly name: string; readonly url: string }
  | { readonly kind: "blank"; readonly name: string }
  | { readonly kind: "file"; readonly file: File };

const XLSX_SAMPLE_FONT_IDENTITIES = ["preview-sans"] as const;

const LATIN_SAMPLE_FONT_IDENTITIES = [
  "preview-sans",
  "preview-bold",
  "preview-italic",
  "preview-bold-italic",
] as const;

interface LiveEditorInstance {
  setTheme(theme: Theme): void;
  setMode(mode: EditorMode): void;
  dispose(): Promise<void>;
}

interface LiveEditorStageProps {
  locale: Locale;
  format: FormatId;
  source: DemoSource;
  theme?: Theme;
  mode?: EditorMode;
  customToolbar?: boolean;
  customCssVars?: Readonly<Record<string, string>>;
  height?: number | string;
  onStatusChange?: (status: {
    loading: boolean;
    error: string | null;
    savedName?: string;
  }) => void;
}

function mimeForFormat(format: SavedDocument["format"]): string {
  switch (format) {
    case "docx":
      return "application/vnd.openxmlformats-officedocument.wordprocessingml.document";
    case "xlsx":
      return "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet";
    case "pptx":
      return "application/vnd.openxmlformats-officedocument.presentationml.presentation";
    case "pdf":
      return "application/pdf";
    case "csv":
      return "text/csv;charset=utf-8";
    case "png":
      return "image/png";
    case "jpeg":
      return "image/jpeg";
    case "html":
      return "text/html;charset=utf-8";
    case "markdown":
      return "text/markdown;charset=utf-8";
  }
}

function triggerDownload(doc: SavedDocument): void {
  const blob =
    doc.blob ??
    (() => {
      const copy = new Uint8Array(doc.bytes.byteLength);
      copy.set(doc.bytes);
      return new Blob([copy], { type: mimeForFormat(doc.format) });
    })();
  const url = URL.createObjectURL(blob);
  const anchor = document.createElement("a");
  anchor.href = url;
  anchor.download = doc.name;
  document.body.appendChild(anchor);
  anchor.click();
  anchor.remove();
  window.setTimeout(() => URL.revokeObjectURL(url), 1000);
}

function supportsWasmGc(): boolean {
  if (typeof WebAssembly !== "object" || typeof Worker !== "function") {
    return false;
  }
  try {
    // Minimal valid WasmGC struct type validation check
    const gcBytes = new Uint8Array([
      0x00, 0x61, 0x73, 0x6d, 0x01, 0x00, 0x00, 0x00, 0x01, 0x05, 0x01, 0x5f,
      0x01, 0x7f, 0x00,
    ]);
    return WebAssembly.validate(gcBytes);
  } catch {
    return false;
  }
}

function CustomSlotToolbar({
  context,
  format,
  labels,
}: {
  context: EditorSlotContext;
  format: FormatId;
  labels: UiMessages["liveEditor"];
}) {
  const runCmd = (id: string) => {
    const snap = context.commands.getSnapshot(id);
    if (!snap || !snap.enabled) return;
    void context.commands.execute(id);
  };

  const buttons: readonly { id: string; label: string }[] =
    format === "pdf"
      ? [
          { id: "undo", label: labels.cmdUndo },
          { id: "redo", label: labels.cmdRedo },
          { id: "save", label: labels.cmdSavePdf },
        ]
      : [
          { id: "undo", label: labels.cmdUndo },
          { id: "redo", label: labels.cmdRedo },
          { id: "bold", label: labels.cmdBold },
          { id: "italic", label: labels.cmdItalic },
          { id: "underline", label: labels.cmdUnderline },
          { id: "save", label: labels.cmdSaveCopy },
        ];

  return (
    <div
      style={{
        display: "flex",
        alignItems: "center",
        justifyContent: "space-between",
        gap: "8px",
        padding: "8px 14px",
        background: "linear-gradient(90deg, #041510 0%, #091e17 100%)",
        borderBottom: "1px solid rgba(105, 236, 191, 0.22)",
        color: "#f4f7f5",
        fontSize: "13px",
      }}
    >
      <div style={{ display: "flex", alignItems: "center", gap: "8px" }}>
        <span
          style={{
            padding: "2px 8px",
            borderRadius: "999px",
            border: "1px solid rgba(105, 236, 191, 0.35)",
            background: "rgba(9, 188, 138, 0.16)",
            color: "#69ecbf",
            fontSize: "11px",
            fontWeight: 600,
          }}
        >
          {labels.customToolbarBadge}
        </span>
        <span style={{ color: "rgba(244,247,245,0.65)", fontSize: "12px" }}>
          {labels.customToolbarSub}
        </span>
      </div>
      <div style={{ display: "flex", alignItems: "center", gap: "6px" }}>
        {buttons.map((btn) => (
          <button
            key={btn.id}
            type="button"
            onClick={() => runCmd(btn.id)}
            style={{
              padding: "4px 10px",
              borderRadius: "6px",
              border:
                btn.id === "save"
                  ? "1px solid rgba(105, 236, 191, 0.45)"
                  : "1px solid rgba(244, 247, 245, 0.16)",
              background:
                btn.id === "save"
                  ? "rgba(9, 188, 138, 0.22)"
                  : "rgba(255, 255, 255, 0.04)",
              color: "#f4f7f5",
              cursor: "pointer",
              fontSize: "12px",
            }}
          >
            {btn.label}
          </button>
        ))}
      </div>
    </div>
  );
}

function hideNoticeInShadowRoot(root: HTMLElement): void {
  const inject = (shadow: ShadowRoot) => {
    if (shadow.querySelector('style[data-website-hide-notice="true"]')) return;
    const style = root.ownerDocument.createElement("style");
    style.dataset.websiteHideNotice = "true";
    style.textContent = ".wasmoffice-notice { display: none !important; }";
    shadow.appendChild(style);
  };
  if (root.shadowRoot) inject(root.shadowRoot);
  for (const el of root.querySelectorAll("*")) {
    if (el.shadowRoot) inject(el.shadowRoot);
  }
}

export function LiveEditorStage({
  locale,
  format,
  source,
  theme = "dark",
  mode = "edit",
  customToolbar = false,
  customCssVars,
  height = 660,
  onStatusChange,
}: LiveEditorStageProps) {
  const ui = getUiMessages(locale).liveEditor;
  const hostRef = useRef<HTMLDivElement>(null);
  const instanceRef = useRef<LiveEditorInstance | undefined>(undefined);
  const themeRef = useRef<Theme>(theme);
  const modeRef = useRef<EditorMode>(mode);
  themeRef.current = theme;
  modeRef.current = mode;
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [unsupported, setUnsupported] = useState(false);

  const sourceKey =
    source.kind === "url"
      ? `url:${source.url}`
      : source.kind === "blank"
        ? `blank:${source.name}`
        : `file:${source.file.name}:${source.file.size}:${source.file.lastModified}`;

  useEffect(() => {
    instanceRef.current?.setTheme(theme);
  }, [theme]);

  useEffect(() => {
    instanceRef.current?.setMode(mode);
  }, [mode]);

  useEffect(() => {
    const container = hostRef.current;
    if (!container) return;

    if (!supportsWasmGc()) {
      setUnsupported(true);
      setLoading(false);
      onStatusChange?.({ loading: false, error: ui.unsupportedBrowserError });
      return;
    }

    const abort = new AbortController();
    let mounted: LiveEditorInstance | undefined;
    let disposed = false;

    const shadowObserver = new MutationObserver(() => {
      hideNoticeInShadowRoot(container);
    });
    shadowObserver.observe(container, { childList: true, subtree: true });
    hideNoticeInShadowRoot(container);

    const run = async () => {
      setUnsupported(false);
      setLoading(true);
      setError(null);
      onStatusChange?.({ loading: true, error: null });

      const loadInput = async (): Promise<
        | { name: string; bytes: Uint8Array }
        | { name: string; blank: true }
        | File
      > => {
        if (source.kind === "file") {
          return source.file;
        }
        if (source.kind === "blank") {
          return { name: source.name, blank: true };
        }
        const res = await fetch(source.url, { signal: abort.signal });
        if (!res.ok) {
          throw new Error(ui.sampleFetchFailed(res.status, source.name));
        }
        const buf = new Uint8Array(await res.arrayBuffer());
        return { name: source.name, bytes: buf };
      };

      const initialTheme = themeRef.current;
      const initialMode = modeRef.current;
      const assetDirectory = `/wasmoffice/${sdkVersion}/`;
      const resources =
        source.kind === "url" && source.url.startsWith("/samples/")
          ? staticAssets({
              directory: assetDirectory,
              fontIdentities:
                format === "xlsx"
                  ? XLSX_SAMPLE_FONT_IDENTITIES
                  : LATIN_SAMPLE_FONT_IDENTITIES,
            })
          : staticAssets({ directory: assetDirectory });

      const commonOpts: CommonOptions = {
        resources,
        theme: initialTheme,
        locale: editorLocaleFor(locale),
        mode: initialMode,
        recovery: false,
        signal: abort.signal,
        onSave: (saved) => {
          triggerDownload(saved);
          onStatusChange?.({
            loading: false,
            error: null,
            savedName: saved.name,
          });
        },
        ...(customToolbar
          ? {
              slots: {
                toolbar: (ctx: EditorSlotContext) => (
                  <CustomSlotToolbar context={ctx} format={format} labels={ui} />
                ),
              },
            }
          : {}),
      };

      // Dynamic browser-only import runs in parallel with sample download
      let instance: LiveEditorInstance;
      if (format === "docx") {
        const [docInput, mod] = await Promise.all([
          loadInput(),
          import("@wasmoffice/react/docx"),
        ]);
        abort.signal.throwIfAborted();
        instance = await mod.mountEditor(container, {
          ...commonOpts,
          document:
            docInput instanceof File
              ? {
                  name: docInput.name,
                  bytes: new Uint8Array(await docInput.arrayBuffer()),
                }
              : docInput,
        });
      } else if (format === "xlsx") {
        const [docInput, mod] = await Promise.all([
          loadInput(),
          import("@wasmoffice/react/xlsx"),
        ]);
        abort.signal.throwIfAborted();
        instance = await mod.mountEditor(container, {
          ...commonOpts,
          document:
            docInput instanceof File
              ? {
                  name: docInput.name,
                  bytes: new Uint8Array(await docInput.arrayBuffer()),
                }
              : docInput,
        });
      } else if (format === "pptx") {
        const [docInput, mod] = await Promise.all([
          loadInput(),
          import("@wasmoffice/react/pptx"),
        ]);
        abort.signal.throwIfAborted();
        instance = await mod.mountEditor(container, {
          ...commonOpts,
          document: docInput,
        });
      } else {
        const [docInput, mod] = await Promise.all([
          loadInput(),
          import("@wasmoffice/react/pdf"),
        ]);
        abort.signal.throwIfAborted();
        instance = await mod.mountEditor(container, {
          ...commonOpts,
          document: docInput,
        });
      }

      if (disposed || abort.signal.aborted) {
        await instance.dispose();
        return;
      }

      mounted = instance;
      instanceRef.current = instance;
      if (themeRef.current !== initialTheme) {
        instance.setTheme(themeRef.current);
      }
      if (modeRef.current !== initialMode) {
        instance.setMode(modeRef.current);
      }
      hideNoticeInShadowRoot(container);
      setLoading(false);
      onStatusChange?.({ loading: false, error: null });
      window.dispatchEvent(new CustomEvent("wasmoffice:preview-ready"));
    };

    void run().catch((err: unknown) => {
      if (abort.signal.aborted || disposed) return;
      const msg = err instanceof Error ? err.message : String(err);
      setError(msg);
      setLoading(false);
      onStatusChange?.({ loading: false, error: msg });
    });

    return () => {
      disposed = true;
      abort.abort();
      shadowObserver.disconnect();
      const target = mounted;
      mounted = undefined;
      if (instanceRef.current === target) {
        instanceRef.current = undefined;
      }
      if (target) {
        void target.dispose().catch(() => {});
      }
      container.replaceChildren();
    };
    // Re-mount cleanly whenever format, source, or slot preset changes; theme/mode update in place
  }, [locale, format, sourceKey, customToolbar]);

  const cssVars: Record<string, string> = {
    "--wasmoffice-editor-accent": "#09bc8a",
    "--wasmoffice-editor-radius": "8px",
    ...customCssVars,
  };

  return (
    <div
      className="relative w-full overflow-hidden bg-[#040c0a]"
      style={{
        height: typeof height === "number" ? `${height}px` : height,
        ...cssVars,
      }}
    >
      <div
        ref={hostRef}
        className="h-full w-full"
        aria-label={ui.editorAria(format.toUpperCase())}
      />

      {loading ? (
        <div className="pointer-events-none absolute inset-0 z-20 flex flex-col items-center justify-center gap-3 bg-[#020a08]/92 backdrop-blur-sm">
          <div className="h-6 w-6 animate-spin rounded-full border-2 border-[#69ecbf29] border-t-[#69ecbf]" />
          <p className="font-mono text-[12px] text-[#f4f7f58f]">
            {ui.loading(format.toUpperCase())}
          </p>
        </div>
      ) : null}

      {unsupported ? (
        <div className="absolute inset-0 z-30 flex flex-col items-center justify-center gap-3 bg-[#010907] px-6 text-center">
          <span className="rounded-full border border-[#eac66a52] bg-[#eac66a14] px-3 py-1 text-[12px] text-[#eac66a]">
            {ui.envNoticeBadge}
          </span>
          <h3 className="text-[18px] font-medium text-[#f4f7f5]">
            {ui.envNoticeTitle}
          </h3>
          <p className="max-w-[460px] text-[14px] leading-relaxed text-[#f4f7f5a3]">
            {ui.envNoticeBody}
          </p>
        </div>
      ) : null}

      {error && !unsupported ? (
        <div className="absolute inset-0 z-30 flex flex-col items-center justify-center gap-3 bg-[#010907]/95 px-6 text-center">
          <span className="rounded-full border border-[#eb764452] bg-[#eb76441a] px-3 py-1 text-[12px] text-[#eb7644]">
            {ui.loadFailedBadge}
          </span>
          <p className="max-w-[540px] text-[14px] text-[#f4f7f5d1]">{error}</p>
          <p className="text-[12px] text-[#f4f7f580]">
            {ui.loadFailedHint}
          </p>
        </div>
      ) : null}
    </div>
  );
}
