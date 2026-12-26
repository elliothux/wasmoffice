import {
  useCallback,
  useEffect,
  useMemo,
  useRef,
  useState,
  type ReactElement,
  type ReactNode,
} from "react";
import {
  DocxEditor,
  type MountedEditor as MountedDocxEditor,
} from "@wasmoffice/react/docx";
import {
  PdfEditor,
  type MountedEditor as MountedPdfEditor,
} from "@wasmoffice/react/pdf";
import {
  PptxEditor,
  type MountedEditor as MountedPptxEditor,
} from "@wasmoffice/react/pptx";
import {
  XlsxEditor,
  type MountedEditor as MountedXlsxEditor,
} from "@wasmoffice/react/xlsx";
import type {
  EditorMode,
  Locale,
  SavedDocument,
  Theme,
} from "@wasmoffice/ui/types";
import type { BrowserEditorResources } from "@wasmoffice/wasm/assets";
import type {
  LiveActivityState,
  LiveDocumentEntry,
  LiveDocumentFormat,
  LiveSessionStatus,
  LiveTargetLocation,
} from "../live-protocol.js";
import { resolveClientResources } from "./client-resources.js";
import { resolveApiBase } from "./dsh-client-types.js";
import {
  IconEdit,
  IconEye,
  IconHistory,
  IconRefresh,
  IconTarget,
} from "./icons.js";

type AnyMountedProduct =
  MountedPptxEditor | MountedDocxEditor | MountedXlsxEditor | MountedPdfEditor;

interface LoadedInitialDocument {
  readonly instanceKey: string;
  readonly name: string;
  readonly bytes: Uint8Array;
  readonly resources: BrowserEditorResources;
  readonly revision: number;
}

export interface DocumentCanvasProps {
  readonly sessionId: string;
  readonly documentKey: string;
  readonly relativePath?: string | undefined;
  readonly format: LiveDocumentFormat;
  readonly name: string;
  readonly revision: number;
  readonly status: LiveSessionStatus;
  readonly activity?: LiveActivityState | undefined;
  readonly lastChangeSummary?: string | undefined;
  readonly activePageIndex?: number | undefined;
  readonly targetLocation?: LiveTargetLocation | undefined;
  readonly documents: readonly LiveDocumentEntry[];
  readonly onSelectDocument: (key: string) => void;
  readonly timelineOpen: boolean;
  readonly onToggleTimeline: () => void;
  readonly stepCount: number;
  readonly onRefresh: () => void;
  readonly locale?: string | undefined;
  readonly t: (key: string) => string;
}

function readBodyTheme(): Theme {
  if (typeof document === "undefined" || !document.body) return "light";
  return document.body.hasAttribute("data-ds-dark-theme") ? "dark" : "light";
}

function useDshTheme(): Theme {
  const [theme, setTheme] = useState<Theme>(readBodyTheme);
  useEffect(() => {
    setTheme(readBodyTheme());
    if (
      typeof document === "undefined" ||
      !document.body ||
      typeof MutationObserver === "undefined"
    ) {
      return;
    }
    const observer = new MutationObserver(() => {
      setTheme(readBodyTheme());
    });
    observer.observe(document.body, {
      attributes: true,
      attributeFilter: ["data-ds-dark-theme"],
    });
    return () => observer.disconnect();
  }, []);
  return theme;
}

function toUiLocale(raw: string | undefined): Locale {
  return raw?.toLowerCase().startsWith("en") ? "en-US" : "zh-CN";
}

function isHandleModified(handle: AnyMountedProduct | null): boolean {
  if (!handle) return false;
  try {
    return handle.getSnapshot().modified;
  } catch {
    return false;
  }
}

function buildDocumentApiUrl(
  sessionId: string,
  documentKey: string,
  relativePath: string | undefined,
  revision: number,
  includeRev = true,
): string {
  const params = new URLSearchParams({
    sessionId,
    key: documentKey,
  });
  if (includeRev) params.set("rev", String(revision));
  if (relativePath) params.set("path", relativePath);
  return `${resolveApiBase()}/document?${params.toString()}`;
}

async function fetchDocumentBytes(
  url: string,
  signal: AbortSignal,
): Promise<Uint8Array> {
  const res = await fetch(url, { cache: "no-store", signal });
  if (!res.ok) {
    const text = await res.text().catch(() => "");
    throw new Error(text || `HTTP ${res.status}`);
  }
  return new Uint8Array(await res.arrayBuffer());
}

function downloadSavedDocument(
  saved: SavedDocument,
  fallbackBytes: Uint8Array,
): void {
  if (typeof document === "undefined" || typeof URL === "undefined") return;
  const blob =
    saved.blob ??
    new Blob([new Uint8Array(fallbackBytes)], {
      type: "application/octet-stream",
    });
  const href = URL.createObjectURL(blob);
  const anchor = document.createElement("a");
  anchor.href = href;
  anchor.download = saved.name;
  anchor.click();
  window.setTimeout(() => URL.revokeObjectURL(href), 1_000);
}

async function applyTargetNavigation(
  handle: AnyMountedProduct,
  activePageIndex: number | undefined,
  targetLocation: LiveTargetLocation | undefined,
): Promise<void> {
  if (handle.format === "pptx") {
    const data = handle.editor.getSnapshot().data as {
      readonly slides?: readonly { readonly id: string }[];
    };
    const slides = Array.isArray(data?.slides) ? data.slides : [];
    const targetIdx =
      activePageIndex ??
      (targetLocation?.format === "pptx"
        ? targetLocation.slideIndex
        : undefined);
    if (targetIdx !== undefined && slides.length > 0) {
      const clamped = Math.max(0, Math.min(slides.length - 1, targetIdx));
      const slide = slides[clamped];
      if (slide) {
        await handle.editor
          .showSlide(slide.id, { focusCanvas: false })
          .catch(() => {});
      }
    }
    return;
  }
  if (handle.format === "xlsx" && targetLocation?.format === "xlsx") {
    const data = handle.editor.getSnapshot().data as {
      readonly query?: {
        readonly sheets?: readonly {
          readonly id: string;
          readonly name: string;
          readonly state?: string;
        }[];
      };
    };
    const sheets = (data?.query?.sheets ?? []).filter(
      (sheet) => sheet.state !== "veryHidden",
    );
    const match =
      (targetLocation.sheetName
        ? sheets.find((sheet) => sheet.name === targetLocation.sheetName)
        : undefined) ??
      (targetLocation.sheetIndex !== undefined
        ? sheets[targetLocation.sheetIndex]
        : undefined);
    if (match) {
      await handle.editor.showSheet(match.id).catch(() => {});
    }
    return;
  }
  if (
    handle.format === "pdf" &&
    targetLocation?.format === "pdf" &&
    targetLocation.page !== undefined
  ) {
    const pages = handle.editor.snapshot.pages;
    if (pages.length > 0) {
      const clamped = Math.max(
        0,
        Math.min(pages.length - 1, targetLocation.page),
      );
      const page = pages[clamped];
      if (page) {
        await handle.editor.goToPage(page.id).catch(() => {});
      }
    }
    return;
  }
  if (
    handle.format === "docx" &&
    targetLocation?.format === "docx" &&
    targetLocation.blockIndex !== undefined
  ) {
    await handle.editor
      .goToPage(Math.max(0, targetLocation.blockIndex))
      .catch(() => {});
  }
}

/**
 * Mounts WasmOffice's native Shadow DOM React editor/viewer inside a DSH
 * right-sidebar tab, defaulting to clean preview mode with an in-caption Edit
 * toggle and atomic workspace save-back via `PUT /wasmoffice-api/document`.
 */
export function DocumentCanvas(props: DocumentCanvasProps): ReactElement {
  const {
    sessionId,
    documentKey,
    relativePath,
    format,
    name,
    revision,
    status,
    activity,
    lastChangeSummary,
    activePageIndex,
    targetLocation,
    documents,
    onSelectDocument,
    timelineOpen,
    onToggleTimeline,
    stepCount,
    onRefresh,
    locale,
    t,
  } = props;

  const theme = useDshTheme();
  const uiLocale = toUiLocale(locale);
  const isDeckPreview = documentKey.startsWith("deck:");
  const isEditing = status === "editing";
  const instanceKey = `${sessionId}:${documentKey}:${format}`;

  const [mode, setMode] = useState<EditorMode>("view");
  const [initialPayload, setInitialPayload] =
    useState<LoadedInitialDocument | null>(null);
  const [loading, setLoading] = useState(true);
  const [syncing, setSyncing] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [followAgent, setFollowAgent] = useState(true);
  const [recentSummary, setRecentSummary] = useState<string | null>(null);
  const [externalUpdatePending, setExternalUpdatePending] = useState(false);
  const [manualReloadToken, setManualReloadToken] = useState(0);
  const [readyToken, setReadyToken] = useState(0);

  const handleRef = useRef<AnyMountedProduct | null>(null);
  const modeRef = useRef<EditorMode>(mode);
  const followAgentRef = useRef(followAgent);
  const mountedRevisionRef = useRef<number>(revision);
  const lastSavedRevisionRef = useRef<number | null>(null);
  const lastManualTokenRef = useRef<number>(0);
  const activePageIndexRef = useRef(activePageIndex);
  const targetLocationRef = useRef(targetLocation);
  const lastSummaryRef = useRef(lastChangeSummary);
  const summaryTimerRef = useRef<ReturnType<typeof setTimeout> | null>(null);

  modeRef.current = mode;
  followAgentRef.current = followAgent;
  activePageIndexRef.current = activePageIndex;
  targetLocationRef.current = targetLocation;
  lastSummaryRef.current = lastChangeSummary;

  const showSummaryToast = useCallback((summary: string | undefined): void => {
    if (!summary) return;
    setRecentSummary(summary);
    if (summaryTimerRef.current) clearTimeout(summaryTimerRef.current);
    summaryTimerRef.current = setTimeout(() => {
      setRecentSummary(null);
      summaryTimerRef.current = null;
    }, 2600);
  }, []);

  useEffect(() => {
    return () => {
      if (summaryTimerRef.current) clearTimeout(summaryTimerRef.current);
    };
  }, []);

  // Load initial document bytes + pre-resolved WASM/worker/font resources.
  useEffect(() => {
    const controller = new AbortController();
    let cancelled = false;
    handleRef.current = null;
    setMode("view");
    setExternalUpdatePending(false);
    setFollowAgent(true);
    setError(null);
    setLoading(true);
    setInitialPayload(null);
    lastSavedRevisionRef.current = null;
    mountedRevisionRef.current = revision;

    const loadInitial = async (): Promise<void> => {
      const [resources, bytes] = await Promise.all([
        resolveClientResources(format, controller.signal),
        fetchDocumentBytes(
          buildDocumentApiUrl(sessionId, documentKey, relativePath, revision),
          controller.signal,
        ),
      ]);
      if (cancelled || controller.signal.aborted) return;
      mountedRevisionRef.current = revision;
      setInitialPayload({ instanceKey, name, bytes, resources, revision });
      setLoading(false);
    };

    void loadInitial().catch((err: unknown) => {
      if (cancelled || controller.signal.aborted) return;
      setError(err instanceof Error ? err.message : String(err));
      setLoading(false);
    });

    return () => {
      cancelled = true;
      controller.abort();
    };
    // Intentionally excludes `revision` and `name`: incremental updates reuse the mounted editor.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [sessionId, documentKey, relativePath, format, instanceKey]);

  // Auto-switch unmodified edit session back to preview when Agent starts editing.
  useEffect(() => {
    if (!isEditing || modeRef.current !== "edit") return;
    if (!isHandleModified(handleRef.current)) {
      setMode("view");
    } else {
      setExternalUpdatePending(true);
    }
  }, [isEditing]);

  // Seamless incremental SSE reloads and explicit manual refreshes.
  useEffect(() => {
    if (!initialPayload || initialPayload.instanceKey !== instanceKey) return;
    const isManual = manualReloadToken > lastManualTokenRef.current;
    const revisionChanged = revision !== mountedRevisionRef.current;
    if (!isManual && !revisionChanged) return;

    const mounted = handleRef.current;
    if (!mounted) return;

    if (isManual) {
      lastManualTokenRef.current = manualReloadToken;
    } else if (lastSavedRevisionRef.current === revision) {
      mountedRevisionRef.current = revision;
      return;
    } else if (modeRef.current === "edit" && isHandleModified(mounted)) {
      setExternalUpdatePending(true);
      return;
    }

    const controller = new AbortController();
    let cancelled = false;

    const reload = async (): Promise<void> => {
      setSyncing(true);
      setError(null);
      const bytes = await fetchDocumentBytes(
        buildDocumentApiUrl(sessionId, documentKey, relativePath, revision),
        controller.signal,
      );
      if (cancelled || controller.signal.aborted) return;
      const opened = await mounted.open(
        { name, bytes },
        { signal: controller.signal },
      );
      if (!opened || cancelled || controller.signal.aborted) return;
      mountedRevisionRef.current = revision;
      setExternalUpdatePending(false);
      if (followAgentRef.current) {
        await applyTargetNavigation(
          mounted,
          activePageIndexRef.current,
          targetLocationRef.current,
        );
      }
      setSyncing(false);
      if (!isManual) {
        showSummaryToast(lastSummaryRef.current);
      }
    };

    void reload().catch((err: unknown) => {
      if (cancelled || controller.signal.aborted) return;
      setSyncing(false);
      setError(err instanceof Error ? err.message : String(err));
    });

    return () => {
      cancelled = true;
      controller.abort();
    };
  }, [
    initialPayload,
    instanceKey,
    sessionId,
    documentKey,
    relativePath,
    name,
    revision,
    manualReloadToken,
    readyToken,
    showSummaryToast,
  ]);

  const handleSave = useCallback(
    async (saved: SavedDocument): Promise<void> => {
      const bytes =
        saved.bytes.byteLength > 0
          ? saved.bytes
          : saved.blob
            ? new Uint8Array(await saved.blob.arrayBuffer())
            : new Uint8Array();
      const saveBackToWorkspace =
        !isDeckPreview && saved.format === format && saved.name === name;
      if (!saveBackToWorkspace) {
        downloadSavedDocument(saved, bytes);
        return;
      }
      const url = buildDocumentApiUrl(
        sessionId,
        documentKey,
        relativePath,
        revision,
        false,
      );
      const res = await fetch(url, {
        method: "PUT",
        headers: { "content-type": "application/octet-stream" },
        body: new Uint8Array(bytes),
      });
      if (!res.ok) {
        const text = await res.text().catch(() => "");
        let detail = text;
        try {
          const parsed = JSON.parse(text) as { message?: string };
          if (typeof parsed.message === "string" && parsed.message.length > 0) {
            detail = parsed.message;
          }
        } catch {
          /* Keep raw response body. */
        }
        throw new Error(detail || `${t("saveFailed")} (HTTP ${res.status})`);
      }
      const payload = (await res.json().catch(() => ({}))) as {
        revision?: number;
      };
      if (typeof payload.revision === "number") {
        lastSavedRevisionRef.current = payload.revision;
        mountedRevisionRef.current = payload.revision;
      }
      setExternalUpdatePending(false);
    },
    [
      isDeckPreview,
      format,
      name,
      sessionId,
      documentKey,
      relativePath,
      revision,
      t,
    ],
  );

  const handleEditorReady = useCallback((instance: AnyMountedProduct): void => {
    handleRef.current = instance;
    setReadyToken((value) => value + 1);
    if (
      activePageIndexRef.current !== undefined ||
      targetLocationRef.current !== undefined
    ) {
      void applyTargetNavigation(
        instance,
        activePageIndexRef.current,
        targetLocationRef.current,
      );
    }
  }, []);

  const handleEditorError = useCallback((err: unknown): void => {
    if (!handleRef.current) {
      setError(err instanceof Error ? err.message : String(err));
    }
  }, []);

  const triggerManualRefresh = useCallback((): void => {
    onRefresh();
    setManualReloadToken((value) => value + 1);
  }, [onRefresh]);

  const toggleMode = useCallback((): void => {
    if (isDeckPreview || isEditing) return;
    setMode((prev) => {
      const next: EditorMode = prev === "view" ? "edit" : "view";
      if (
        next === "view" &&
        externalUpdatePending &&
        !isHandleModified(handleRef.current)
      ) {
        setManualReloadToken((value) => value + 1);
      }
      return next;
    });
  }, [isDeckPreview, isEditing, externalUpdatePending]);

  const editDisabled = isDeckPreview || isEditing;
  const editDisabledReason = isDeckPreview
    ? t("editDisabledDeck")
    : isEditing
      ? t("editDisabledLive")
      : undefined;

  // Renders inside WasmOffice's ShadowRoot `<header class="wasmoffice-caption">`.
  // Use WasmOffice's own classes/tokens rather than light-DOM `.wo-dsh-*` selectors.
  const renderCaptionActions = useCallback((): ReactNode => {
    return (
      <>
        {documents.length > 1 &&
          documents.some((doc) => doc.key === documentKey) && (
            <select
              aria-label={name}
              value={documentKey}
              onChange={(event) => onSelectDocument(event.target.value)}
              style={{
                maxWidth: 140,
                minWidth: 0,
                height: "var(--wasmoffice-ui-control, 28px)",
                padding: "0 6px",
                border: "1px solid var(--wasmoffice-ui-line-strong, #cbd5e1)",
                borderRadius: "var(--wasmoffice-ui-radius-sm, 6px)",
                background: "var(--wasmoffice-ui-surface, transparent)",
                color: "var(--wasmoffice-ui-ink, inherit)",
                font: "inherit",
                fontSize: 12,
                cursor: "pointer",
              }}
            >
              {documents.map((doc) => (
                <option key={doc.key} value={doc.key}>
                  {doc.name}
                </option>
              ))}
            </select>
          )}
        {(isEditing || isDeckPreview) && (
          <span
            role="status"
            style={{
              display: "inline-flex",
              alignItems: "center",
              gap: 5,
              padding: "0 8px",
              height: 22,
              borderRadius: 999,
              fontSize: 11,
              fontWeight: 500,
              whiteSpace: "nowrap",
              color: isEditing ? "#d97706" : "#0284c7",
              background: isEditing
                ? "rgba(245, 158, 11, 0.14)"
                : "rgba(56, 189, 248, 0.14)",
            }}
          >
            <span
              aria-hidden="true"
              style={{
                width: 6,
                height: 6,
                borderRadius: 999,
                background: "currentColor",
              }}
            />
            {isEditing ? t("statusEditing") : t("statusDraft")}
          </span>
        )}
        <button
          type="button"
          className="wasmoffice-caption-command"
          data-emphasis={mode === "edit" || undefined}
          disabled={editDisabled}
          title={
            editDisabledReason ??
            t(mode === "edit" ? "previewMode" : "editMode")
          }
          aria-pressed={mode === "edit"}
          onClick={toggleMode}
        >
          {mode === "edit" ? <IconEye /> : <IconEdit />}
          {mode === "edit" ? t("previewMode") : t("editMode")}
        </button>
        <button
          type="button"
          className={
            stepCount > 0
              ? "wasmoffice-caption-command"
              : "wasmoffice-caption-icon"
          }
          aria-pressed={timelineOpen}
          title={t("timelineToggle")}
          aria-label={t("timelineToggle")}
          onClick={onToggleTimeline}
        >
          <IconHistory />
          {stepCount > 0 ? <span>{stepCount}</span> : null}
        </button>
        <button
          type="button"
          className="wasmoffice-caption-icon"
          title={t("refresh")}
          aria-label={t("refresh")}
          onClick={triggerManualRefresh}
        >
          <IconRefresh />
        </button>
      </>
    );
  }, [
    documents,
    name,
    documentKey,
    onSelectDocument,
    isEditing,
    isDeckPreview,
    mode,
    editDisabled,
    editDisabledReason,
    toggleMode,
    stepCount,
    timelineOpen,
    onToggleTimeline,
    triggerManualRefresh,
    t,
  ]);

  const slots = useMemo(
    () =>
      mode === "view"
        ? { toolbar: null, actions: renderCaptionActions }
        : { actions: renderCaptionActions },
    [mode, renderCaptionActions],
  );

  const resumeFollowAndJump = (): void => {
    setFollowAgent(true);
    const handle = handleRef.current;
    if (!handle) return;
    void applyTargetNavigation(
      handle,
      activePageIndexRef.current,
      targetLocationRef.current,
    );
  };

  const hasMountedPayload =
    initialPayload !== null && initialPayload.instanceKey === instanceKey;
  const showActivityBar =
    externalUpdatePending || isEditing || syncing || recentSummary !== null;

  const editorNode = useMemo(() => {
    if (!hasMountedPayload || !initialPayload) return null;
    const sharedDoc = {
      name: initialPayload.name,
      bytes: initialPayload.bytes,
    };
    if (format === "pptx") {
      return (
        <PptxEditor
          key={initialPayload.instanceKey}
          document={sharedDoc}
          resources={initialPayload.resources}
          mode={mode}
          theme={theme}
          locale={uiLocale}
          recovery={false}
          allowDropOpen={false}
          slots={slots}
          onSave={handleSave}
          onReady={handleEditorReady}
          onError={handleEditorError}
        />
      );
    }
    if (format === "docx") {
      return (
        <DocxEditor
          key={initialPayload.instanceKey}
          document={sharedDoc}
          resources={initialPayload.resources}
          mode={mode}
          theme={theme}
          locale={uiLocale}
          recovery={false}
          allowDropOpen={false}
          slots={slots}
          onSave={handleSave}
          onReady={handleEditorReady}
          onError={handleEditorError}
        />
      );
    }
    if (format === "xlsx") {
      return (
        <XlsxEditor
          key={initialPayload.instanceKey}
          document={sharedDoc}
          resources={initialPayload.resources}
          mode={mode}
          theme={theme}
          locale={uiLocale}
          recovery={false}
          allowDropOpen={false}
          slots={slots}
          onSave={handleSave}
          onReady={handleEditorReady}
          onError={handleEditorError}
        />
      );
    }
    return (
      <PdfEditor
        key={initialPayload.instanceKey}
        document={sharedDoc}
        resources={initialPayload.resources}
        mode={mode}
        theme={theme}
        locale={uiLocale}
        recovery={false}
        allowDropOpen={false}
        slots={slots}
        onSave={handleSave}
        onReady={handleEditorReady}
        onError={handleEditorError}
      />
    );
  }, [
    hasMountedPayload,
    initialPayload,
    format,
    mode,
    theme,
    uiLocale,
    slots,
    handleSave,
    handleEditorReady,
    handleEditorError,
  ]);

  return (
    <div className="wo-dsh-stage" data-format={format}>
      <div className="wo-dsh-editor-wrap">{editorNode}</div>

      {showActivityBar && (
        <div
          className={`wo-dsh-activity-bar${externalUpdatePending ? " is-warning" : !isEditing && !syncing ? " is-done" : ""}`}
          role="status"
          aria-live="polite"
        >
          <span
            className={`wo-dsh-dot${isEditing || syncing ? " is-pulsing" : ""}`}
            aria-hidden="true"
          />
          <span className="wo-dsh-activity-badge">
            {externalUpdatePending
              ? t("agentBadge")
              : isEditing || syncing
                ? t("agentBadge")
                : t("updatedPrefix")}
          </span>
          <span className="wo-dsh-activity-label">
            {externalUpdatePending
              ? t("externalUpdateNotice")
              : isEditing || syncing
                ? (activity?.label ?? t("syncing"))
                : recentSummary}
          </span>
          {externalUpdatePending && (
            <button
              type="button"
              className="wo-dsh-btn"
              onClick={triggerManualRefresh}
            >
              <IconRefresh size={12} />
              <span>{t("refresh")}</span>
            </button>
          )}
          {!externalUpdatePending && isEditing && (
            <>
              <button
                type="button"
                className="wo-dsh-btn"
                onClick={() => setFollowAgent((prev) => !prev)}
              >
                <span>
                  {followAgent ? t("followAgent") : t("followingPaused")}
                </span>
              </button>
              {!followAgent && (
                <button
                  type="button"
                  className="wo-dsh-btn"
                  onClick={resumeFollowAndJump}
                >
                  <IconTarget size={12} />
                  <span>{t("jumpToAgent")}</span>
                </button>
              )}
            </>
          )}
        </div>
      )}

      {loading && !hasMountedPayload && (
        <div className="wo-dsh-overlay">
          <div className="wo-dsh-spinner" aria-hidden="true" />
          <span>{t("loading")}</span>
        </div>
      )}

      {error && !loading && (
        <div className="wo-dsh-overlay">
          <div className="wo-dsh-overlay-error">{error}</div>
          <button
            type="button"
            className="wo-dsh-btn"
            onClick={triggerManualRefresh}
          >
            <IconRefresh size={12} />
            <span>{t("refresh")}</span>
          </button>
        </div>
      )}
    </div>
  );
}
