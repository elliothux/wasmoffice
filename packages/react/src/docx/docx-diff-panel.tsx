import {
  useCallback,
  useEffect,
  useRef,
  useState,
  type ChangeEvent,
  type KeyboardEvent,
} from "react";
import type {
  DocxCompareOptions,
  DocxDiffController,
  DocxDiffGeometry,
  DocxDiffItem,
  DocxDiffState,
  DocumentEditor,
} from "@wasmoffice/docx/web";
import { EditorPanel } from "@wasmoffice/ui";
import { Icon } from "@wasmoffice/ui/icons";
import { messages } from "@wasmoffice/ui/messages";
import type { EditorController, OwnedFile, UiSnapshot } from "./context.js";

import {
  clearOverlayLayer,
  diffKindLabel,
  errorText,
  findSurfaceViewport,
  formatTruncationNotice,
  isAbortError,
  isEditableTarget,
  isReviewView,
  parseAnchorRange,
  readFileWithAbort,
  renderOverlayRects,
  REVIEW_VIEWS,
  ZOOM_PRESETS,
  type DiffReviewView,
  type PanelPhase,
} from "./docx-diff-overlay.js";

export interface DocxDiffPanelProps {
  controller: EditorController;
  state: UiSnapshot;
  file: OwnedFile;
  editor: DocumentEditor;
  disabled: boolean;
  close(): void;
}

function GeometryReadout({
  activeItem,
  activeGeometry,
  leftRectCount,
  zh,
}: {
  activeItem: DocxDiffItem;
  activeGeometry: DocxDiffGeometry | null;
  leftRectCount: number;
  zh: boolean;
}) {
  const anchor = parseAnchorRange(activeItem.leftAnchor);
  const rangeSuffix = anchor
    ? `UTF-16 ${anchor.startUtf16}–${anchor.endUtf16}`
    : "";
  const isLocatable = activeGeometry
    ? activeGeometry.locatable
    : activeItem.locatable;
  let message: string;
  if (
    activeGeometry &&
    activeGeometry.locatable &&
    activeGeometry.leftPage !== null
  ) {
    message = zh
      ? `第 ${activeGeometry.leftPage + 1} 页 · ${leftRectCount} 个高亮区域`
      : `Page ${activeGeometry.leftPage + 1} · ${leftRectCount} highlight rect(s)`;
    if (rangeSuffix) message += ` · ${rangeSuffix}`;
  } else if (activeGeometry && !activeGeometry.locatable) {
    message = zh
      ? "无法在当前文档版式中定位此差异。"
      : "This difference is not locatable in the active document layout.";
    if (rangeSuffix) message += ` (${rangeSuffix})`;
  } else if (!activeItem.locatable) {
    message = zh
      ? "此差异无法在版式中定位。"
      : "This difference is not locatable in the layout.";
  } else {
    message = zh ? "正在定位差异位置…" : "Locating difference…";
    if (rangeSuffix) message += ` (${rangeSuffix})`;
  }
  return (
    <div
      data-testid="docx-diff-active-geometry"
      data-diff-page={
        activeGeometry && activeGeometry.leftPage !== null
          ? String(activeGeometry.leftPage)
          : ""
      }
      data-diff-rects={String(leftRectCount)}
      data-diff-locatable={String(isLocatable)}
      className="rounded-md border p-2 text-xs"
      style={{
        borderColor: "var(--wasmoffice-ui-line)",
        background: "var(--wasmoffice-ui-subtle)",
      }}
    >
      <p>{message}</p>
    </div>
  );
}

export function DocxDiffPanel({
  state,
  file,
  editor,
  disabled,
  close,
}: DocxDiffPanelProps) {
  const t = messages(state.locale);
  const zh = state.locale === "zh-CN";
  const snapshot = editor.getSnapshot();
  const initialDocumentId = useRef(snapshot.documentId);

  const [reviewView, setReviewView] = useState<DiffReviewView>("final");
  const [selectedFileName, setSelectedFileName] = useState<string | null>(null);
  const [phase, setPhase] = useState<PanelPhase>("idle");
  const [localError, setLocalError] = useState<string | null>(null);
  const [diffState, setDiffState] = useState<DocxDiffState | null>(null);

  const diffControllerRef = useRef<DocxDiffController | null>(null);
  const unsubscribeRef = useRef<(() => void) | null>(null);
  const abortRef = useRef<AbortController | null>(null);
  const runEpochRef = useRef(0);
  const lastBytesRef = useRef<Uint8Array | null>(null);
  const lastFileRef = useRef<File | null>(null);
  const unmountedRef = useRef(false);
  const overlayLayerRef = useRef<HTMLDivElement | null>(null);
  const lastScrolledKeyRef = useRef<string | null>(null);
  const activeItemButtonRef = useRef<HTMLButtonElement | null>(null);

  const restoreEditorFocus = useCallback(() => {
    const current = editor.getSnapshot();
    if (!current.closed && current.documentId === initialDocumentId.current)
      editor.focus();
  }, [editor]);

  const disposeSession = useCallback(() => {
    runEpochRef.current += 1;
    abortRef.current?.abort();
    abortRef.current = null;
    clearOverlayLayer(overlayLayerRef);
    lastScrolledKeyRef.current = null;
    unsubscribeRef.current?.();
    unsubscribeRef.current = null;
    const ctrl = diffControllerRef.current;
    diffControllerRef.current = null;
    if (ctrl) void ctrl.close();
  }, []);

  const handleClose = useCallback(() => {
    disposeSession();
    lastBytesRef.current = null;
    lastFileRef.current = null;
    close();
  }, [close, disposeSession]);

  useEffect(() => {
    unmountedRef.current = false;
    return () => {
      unmountedRef.current = true;
      disposeSession();
      lastBytesRef.current = null;
      lastFileRef.current = null;
    };
  }, [disposeSession]);

  const executeCompare = useCallback(
    async (
      bytes: Uint8Array,
      view: DiffReviewView,
      epoch: number,
      signal: AbortSignal,
    ): Promise<void> => {
      const options: DocxCompareOptions = {
        reviewView: view,
        signal,
        restoreFocus: restoreEditorFocus,
      };
      clearOverlayLayer(overlayLayerRef);
      lastScrolledKeyRef.current = null;
      setPhase("comparing");
      setLocalError(null);
      try {
        const existing = diffControllerRef.current;
        if (existing && existing.getState().status !== "closed") {
          await existing.recompute(bytes, options);
          if (
            unmountedRef.current ||
            epoch !== runEpochRef.current ||
            signal.aborted
          )
            return;
          setDiffState(existing.getState());
          setPhase("active");
          return;
        }
        const nextController = await editor.review.compare(bytes, options);
        if (
          unmountedRef.current ||
          epoch !== runEpochRef.current ||
          signal.aborted
        ) {
          void nextController.close();
          return;
        }
        diffControllerRef.current = nextController;
        unsubscribeRef.current?.();
        unsubscribeRef.current = nextController.subscribe(() => {
          if (!unmountedRef.current) setDiffState(nextController.getState());
        });
        setDiffState(nextController.getState());
        setPhase("active");
      } catch (error) {
        if (
          unmountedRef.current ||
          epoch !== runEpochRef.current ||
          signal.aborted ||
          isAbortError(error)
        ) {
          return;
        }
        setLocalError(errorText(error, zh));
        setPhase("error");
      }
    },
    [editor, restoreEditorFocus, zh],
  );

  const startFromFile = useCallback(
    async (selected: File, view: DiffReviewView): Promise<void> => {
      disposeSession();
      const abort = new AbortController();
      abortRef.current = abort;
      const epoch = ++runEpochRef.current;
      lastFileRef.current = selected;
      lastBytesRef.current = null;
      setDiffState(null);
      setSelectedFileName(selected.name);
      setLocalError(null);

      const sizeLimit = file.fileInputLimit ?? file.inputLimit;
      if (sizeLimit > 0 && selected.size > sizeLimit) {
        setLocalError(
          zh
            ? `所选文件超过大小上限 (${sizeLimit} 字节)。`
            : `Selected file exceeds the size limit (${sizeLimit} bytes).`,
        );
        setPhase("error");
        return;
      }
      setPhase("reading");
      try {
        const bytes = await readFileWithAbort(selected, abort.signal);
        if (
          unmountedRef.current ||
          epoch !== runEpochRef.current ||
          abort.signal.aborted
        )
          return;
        lastBytesRef.current = bytes;
        await executeCompare(bytes, view, epoch, abort.signal);
      } catch (error) {
        if (
          unmountedRef.current ||
          epoch !== runEpochRef.current ||
          abort.signal.aborted ||
          isAbortError(error)
        ) {
          return;
        }
        setLocalError(errorText(error, zh));
        setPhase("error");
      }
    },
    [disposeSession, executeCompare, file.fileInputLimit, file.inputLimit, zh],
  );

  const handleFileChange = useCallback(
    (event: ChangeEvent<HTMLInputElement>) => {
      const selected = event.currentTarget.files?.[0];
      event.currentTarget.value = "";
      if (selected) void startFromFile(selected, reviewView);
    },
    [reviewView, startFromFile],
  );

  const handleRecompute = useCallback(
    (nextView: DiffReviewView = reviewView) => {
      const bytes = lastBytesRef.current;
      if (bytes) {
        abortRef.current?.abort();
        const abort = new AbortController();
        abortRef.current = abort;
        const epoch = ++runEpochRef.current;
        void executeCompare(bytes, nextView, epoch, abort.signal);
      } else if (lastFileRef.current) {
        void startFromFile(lastFileRef.current, nextView);
      }
    },
    [executeCompare, reviewView, startFromFile],
  );

  const handleReviewViewChange = useCallback(
    (event: ChangeEvent<HTMLSelectElement>) => {
      const value = event.currentTarget.value;
      if (!isReviewView(value)) return;
      setReviewView(value);
      if (lastBytesRef.current || lastFileRef.current) handleRecompute(value);
    },
    [handleRecompute],
  );

  const reportError = useCallback(
    (error: unknown) => {
      if (unmountedRef.current || isAbortError(error)) return;
      setLocalError(errorText(error, zh));
      setPhase("error");
    },
    [zh],
  );

  const handleZoomChange = useCallback(
    (event: ChangeEvent<HTMLSelectElement>) => {
      const parsed = Number(event.currentTarget.value);
      if (!Number.isFinite(parsed) || parsed <= 0 || parsed > 4) return;
      const ctrl = diffControllerRef.current;
      const task =
        ctrl && ctrl.getState().status !== "closed"
          ? ctrl.setZoom(parsed)
          : editor.setZoom(parsed);
      void task.catch(reportError);
    },
    [editor, reportError],
  );

  const activeGeometry = diffState?.activeGeometry ?? null;
  const activeItem: DocxDiffItem | null = diffState?.activeItem ?? null;
  const isBusy =
    phase === "reading" ||
    phase === "comparing" ||
    diffState?.status === "loading";
  const errorMessage = isBusy
    ? null
    : phase === "error"
      ? localError
      : diffState?.status === "error"
        ? (diffState.error ??
          (zh ? "文档比较失败" : "Document comparison failed"))
        : null;
  const isStale =
    !isBusy &&
    errorMessage === null &&
    diffState !== null &&
    (diffState.stale || diffState.status === "stale");
  const hasTruncationWarning =
    diffState !== null &&
    (diffState.truncated || diffState.unrefinedRanges.length > 0);
  const isTrulyEmpty =
    phase === "active" &&
    !isBusy &&
    errorMessage === null &&
    diffState !== null &&
    diffState.status === "ready" &&
    diffState.total === 0 &&
    !diffState.truncated &&
    diffState.unrefinedRanges.length === 0 &&
    !diffState.stale &&
    diffState.error === null;
  const canNavigate =
    !disabled &&
    !isBusy &&
    !isStale &&
    errorMessage === null &&
    diffState !== null &&
    diffState.status === "ready" &&
    diffState.diffId !== null;

  const runNav = useCallback(
    (action: (ctrl: DocxDiffController) => Promise<void>) => {
      const ctrl = diffControllerRef.current;
      if (!ctrl || !canNavigate) return;
      void action(ctrl).catch(reportError);
    },
    [canNavigate, reportError],
  );

  const hasOverlayTarget =
    activeGeometry !== null &&
    activeGeometry.locatable &&
    activeGeometry.leftPage !== null &&
    !isStale &&
    errorMessage === null &&
    diffState?.status === "ready";
  const layoutId = editor.layout.id;

  useEffect(() => {
    if (
      !hasOverlayTarget ||
      !activeGeometry ||
      activeGeometry.leftPage === null
    ) {
      clearOverlayLayer(overlayLayerRef);
      return;
    }
    const targetPage = activeGeometry.leftPage;
    const scrollKey = `${activeGeometry.itemId}:${targetPage}`;
    const sync = () => {
      const shouldScroll = lastScrolledKeyRef.current !== scrollKey;
      if (shouldScroll) lastScrolledKeyRef.current = scrollKey;
      renderOverlayRects(
        file.surface,
        editor,
        activeGeometry,
        overlayLayerRef,
        shouldScroll,
      );
    };
    if (editor.getSnapshot().page !== targetPage) {
      clearOverlayLayer(overlayLayerRef);
      let cancelled = false;
      void editor
        .goToPage(targetPage)
        .then(() => {
          if (!cancelled && !unmountedRef.current) sync();
        })
        .catch(() => {});
      return () => {
        cancelled = true;
      };
    }
    sync();
  }, [
    activeGeometry,
    editor,
    file.surface,
    hasOverlayTarget,
    layoutId,
    snapshot.page,
    snapshot.revision,
    snapshot.zoom,
  ]);

  useEffect(() => {
    if (
      typeof ResizeObserver === "undefined" ||
      !hasOverlayTarget ||
      !activeGeometry
    )
      return;
    const targets = findSurfaceViewport(file.surface);
    if (!targets) return;
    const observer = new ResizeObserver(() => {
      renderOverlayRects(
        file.surface,
        editor,
        activeGeometry,
        overlayLayerRef,
        false,
      );
    });
    observer.observe(targets.viewport);
    observer.observe(targets.canvas);
    return () => observer.disconnect();
  }, [activeGeometry, editor, file.surface, hasOverlayTarget]);

  useEffect(() => {
    activeItemButtonRef.current?.scrollIntoView({ block: "nearest" });
  }, [activeItem?.id]);

  const handleKeyDown = useCallback(
    (event: KeyboardEvent<HTMLElement>) => {
      if (
        event.defaultPrevented ||
        event.nativeEvent.isComposing ||
        event.nativeEvent.keyCode === 229 ||
        event.ctrlKey ||
        event.metaKey ||
        event.altKey
      ) {
        return;
      }
      if (event.key === "F7") {
        event.preventDefault();
        runNav((ctrl) => (event.shiftKey ? ctrl.previous() : ctrl.next()));
        return;
      }
      if (isEditableTarget(event.target)) return;
      if (event.key === "ArrowDown" || event.key === "j") {
        event.preventDefault();
        runNav((ctrl) => ctrl.next());
      } else if (event.key === "ArrowUp" || event.key === "k") {
        event.preventDefault();
        runNav((ctrl) => ctrl.previous());
      } else if (event.key === "Enter") {
        const target = event.target;
        if (
          target instanceof HTMLButtonElement &&
          target.getAttribute("aria-current") !== "true"
        ) {
          return;
        }
        event.preventDefault();
        runNav((ctrl) => ctrl.next());
      }
    },
    [runNav],
  );

  const currentZoom = diffState?.zoom ?? snapshot.zoom;
  const hasCustomZoom = !ZOOM_PRESETS.some(
    (preset) => Math.abs(preset - currentZoom) < 0.001,
  );
  const leftRectCount =
    activeGeometry && activeGeometry.leftPage !== null
      ? activeGeometry.leftRects.filter(
          (rect) => rect.page === activeGeometry.leftPage,
        ).length
      : 0;
  const hasPreviousItem = canNavigate && (diffState?.activeIndex ?? -1) > 0;
  const hasNextItem =
    canNavigate &&
    diffState !== null &&
    diffState.total > 0 &&
    diffState.activeIndex < diffState.total - 1;
  const hasPreviousPage = canNavigate && (diffState?.offset ?? 0) > 0;
  const hasNextPage =
    canNavigate &&
    diffState !== null &&
    diffState.offset + diffState.items.length < diffState.total;
  const rangeStart =
    diffState && diffState.items.length > 0 ? diffState.offset + 1 : 0;
  const rangeEnd = diffState ? diffState.offset + diffState.items.length : 0;

  return (
    <EditorPanel
      label={zh ? "比较文档" : "Compare documents"}
      icon="file-stack"
      closeLabel={t.closePanel}
      close={handleClose}
    >
      <section
        aria-label={zh ? "文档比较" : "Document comparison"}
        aria-busy={isBusy}
        aria-keyshortcuts="ArrowDown ArrowUp j k Enter F7 Shift+F7 Escape"
        tabIndex={-1}
        data-testid="docx-diff-panel"
        onKeyDown={handleKeyDown}
      >
        <label>
          <Icon name="upload" />
          <span>
            {selectedFileName ??
              (zh
                ? "选择待比较的 .docx 文件"
                : "Choose a .docx file to compare")}
          </span>
          <input
            type="file"
            accept=".docx"
            disabled={disabled}
            aria-label={
              zh ? "选择待比较的 DOCX 文件" : "Select DOCX file to compare"
            }
            data-testid="docx-diff-file-input"
            onChange={handleFileChange}
          />
        </label>

        <label>
          {zh ? "审阅视图" : "Review view"}
          <select
            aria-label={zh ? "审阅视图" : "Review view"}
            data-testid="docx-diff-review-view"
            value={reviewView}
            disabled={disabled}
            onChange={handleReviewViewChange}
          >
            {REVIEW_VIEWS.map((option) => (
              <option key={option.value} value={option.value}>
                {zh ? option.zh : option.en}
              </option>
            ))}
          </select>
        </label>

        <label>
          {zh ? "缩放" : "Zoom"}
          <select
            aria-label={zh ? "比较视图缩放" : "Comparison zoom"}
            data-testid="docx-diff-zoom"
            value={String(currentZoom)}
            disabled={disabled}
            onChange={handleZoomChange}
          >
            {hasCustomZoom && (
              <option value={String(currentZoom)}>
                {Math.round(currentZoom * 100)}%
              </option>
            )}
            {ZOOM_PRESETS.map((preset) => (
              <option key={preset} value={String(preset)}>
                {Math.round(preset * 100)}%
              </option>
            ))}
          </select>
        </label>

        {isBusy && (
          <p role="status" aria-live="polite" data-testid="docx-diff-loading">
            {phase === "reading"
              ? zh
                ? "正在读取待比较文件…"
                : "Reading comparison file…"
              : zh
                ? "正在比较文档…"
                : "Comparing documents…"}
          </p>
        )}

        {errorMessage !== null && (
          <div
            role="alert"
            data-testid="docx-diff-error-banner"
            className="flex flex-col gap-2 rounded-md border p-2"
            style={{
              borderColor: "var(--wasmoffice-ui-danger)",
              color: "var(--wasmoffice-ui-danger)",
              background:
                "color-mix(in srgb, var(--wasmoffice-ui-danger) 8%, var(--wasmoffice-ui-surface))",
            }}
          >
            <p style={{ color: "inherit" }}>{errorMessage}</p>
            {(lastBytesRef.current !== null ||
              lastFileRef.current !== null) && (
              <button
                type="button"
                data-testid="docx-diff-retry"
                onClick={() => handleRecompute()}
              >
                <Icon name="refresh" />
                {zh ? "重试" : "Retry"}
              </button>
            )}
          </div>
        )}

        {isStale && (
          <div
            role="status"
            aria-live="polite"
            data-testid="docx-diff-stale-banner"
            className="flex flex-col gap-2 rounded-md border p-2"
            style={{
              borderColor: "#d97706",
              background: "rgba(245, 158, 11, 0.12)",
            }}
          >
            <p>
              {zh
                ? "当前文档在比较后已修改，请重新比较以更新差异列表。"
                : "The active document changed since this comparison. Recompute to refresh results."}
            </p>
            <button
              type="button"
              data-testid="docx-diff-recompute"
              onClick={() => handleRecompute()}
            >
              <Icon name="refresh" />
              {zh ? "重新比较" : "Recompute"}
            </button>
          </div>
        )}

        {hasTruncationWarning && diffState && (
          <div
            role="status"
            aria-live="polite"
            data-testid="docx-diff-truncated-warning"
            data-diff-truncated={String(diffState.truncated)}
            data-diff-unrefined-count={String(diffState.unrefinedRanges.length)}
            className="rounded-md border p-2"
            style={{
              borderColor: "#d97706",
              background: "rgba(245, 158, 11, 0.12)",
            }}
          >
            <p>
              {formatTruncationNotice(
                diffState.truncated,
                diffState.unrefinedRanges.length,
                zh,
              )}
            </p>
          </div>
        )}

        {isTrulyEmpty && (
          <p role="status" aria-live="polite" data-testid="docx-diff-empty">
            {zh ? "无差异" : "No differences found"}
          </p>
        )}

        {diffState && diffState.total > 0 && (
          <>
            <p role="status" aria-live="polite" data-testid="docx-diff-summary">
              {zh
                ? `第 ${diffState.activeIndex >= 0 ? diffState.activeIndex + 1 : 0} / ${diffState.total} 处差异（显示 ${rangeStart}–${rangeEnd}）`
                : `Difference ${diffState.activeIndex >= 0 ? diffState.activeIndex + 1 : 0} of ${diffState.total} (showing ${rangeStart}–${rangeEnd})`}
            </p>
            <div className="flex flex-wrap gap-2">
              <button
                type="button"
                disabled={!hasPreviousItem}
                data-testid="docx-diff-prev"
                onClick={() => runNav((ctrl) => ctrl.previous())}
              >
                <Icon name="chevron-up" />
                {zh ? "上一处" : "Previous"}
              </button>
              <button
                type="button"
                disabled={!hasNextItem}
                data-testid="docx-diff-next"
                onClick={() => runNav((ctrl) => ctrl.next())}
              >
                <Icon name="chevron-down" />
                {zh ? "下一处" : "Next"}
              </button>
            </div>
            {activeItem && (
              <GeometryReadout
                activeItem={activeItem}
                activeGeometry={activeGeometry}
                leftRectCount={leftRectCount}
                zh={zh}
              />
            )}
            <ol
              aria-label={zh ? "差异列表" : "Differences"}
              data-testid="docx-diff-list"
              className="wasmoffice-docx-revisions"
            >
              {diffState.items.map((item) => {
                const isActive = activeItem?.id === item.id;
                return (
                  <li
                    key={item.id}
                    aria-current={isActive ? "true" : undefined}
                    data-active={isActive ? "true" : undefined}
                  >
                    <button
                      ref={isActive ? activeItemButtonRef : undefined}
                      type="button"
                      disabled={!canNavigate}
                      aria-current={isActive ? "true" : undefined}
                      data-active={isActive ? "true" : undefined}
                      data-diff-item-id={item.id}
                      onClick={() => runNav((ctrl) => ctrl.goTo(item.id))}
                      className="flex flex-col items-start gap-1 rounded"
                      style={{ whiteSpace: "normal", textAlign: "left" }}
                    >
                      <span className="flex flex-wrap items-center gap-1">
                        <span
                          data-diff-kind={item.kind}
                          className="rounded px-1.5 py-0.5 text-[11px] font-semibold"
                          style={{
                            color: "var(--wasmoffice-ui-accent)",
                            background: "var(--wasmoffice-ui-accent-soft)",
                          }}
                        >
                          {diffKindLabel(item.kind, zh)}
                        </span>
                        {!item.locatable && (
                          <span
                            className="rounded px-1.5 py-0.5 text-[11px]"
                            style={{
                              color: "var(--wasmoffice-ui-muted)",
                              background: "var(--wasmoffice-ui-subtle)",
                            }}
                          >
                            {zh ? "不可定位" : "Unlocatable"}
                          </span>
                        )}
                        {item.recalcImpact && (
                          <span
                            className="rounded px-1.5 py-0.5 text-[11px]"
                            style={{
                              color: "#92400e",
                              background: "rgba(245, 158, 11, 0.16)",
                            }}
                          >
                            {zh ? "影响重算" : "Recalc"}
                          </span>
                        )}
                      </span>
                      <span style={{ whiteSpace: "pre-wrap" }}>
                        {item.summary}
                      </span>
                    </button>
                  </li>
                );
              })}
            </ol>
            {diffState.total > diffState.limit && (
              <div className="flex flex-wrap gap-2">
                <button
                  type="button"
                  disabled={!hasPreviousPage}
                  data-testid="docx-diff-page-prev"
                  onClick={() =>
                    runNav((ctrl) =>
                      ctrl.loadPage(
                        Math.max(0, diffState.offset - diffState.limit),
                        diffState.limit,
                      ),
                    )
                  }
                >
                  <Icon name="chevron-left" />
                  {zh ? "上一页" : "Prev page"}
                </button>
                <button
                  type="button"
                  disabled={!hasNextPage}
                  data-testid="docx-diff-page-next"
                  onClick={() =>
                    runNav((ctrl) =>
                      ctrl.loadPage(
                        Math.min(
                          diffState.offset + diffState.limit,
                          Math.max(0, diffState.total - 1),
                        ),
                        diffState.limit,
                      ),
                    )
                  }
                >
                  <Icon name="chevron-right" />
                  {zh ? "下一页" : "Next page"}
                </button>
              </div>
            )}
          </>
        )}
      </section>
    </EditorPanel>
  );
}
