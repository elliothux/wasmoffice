import type { ProtocolDiffPageResult } from "@wasmoffice/wasm/protocol-manifest";
import type { ProtocolDocxDiffGeometryResult } from "../core/protocol.generated.js";
import {
  abortError,
  buildCompareRequest,
  closeRemoteDiff,
  errorMessage,
  freezeGeometry,
  isDocumentErrorCode,
  linkAbortSignal,
  MAX_PAGE_SIZE,
  mergeConfig,
  raceAbort,
  RESET_DIFF_FIELDS,
  validateOffset,
  validatePageSize,
  validateTarget,
  validateZoom,
  type CompareConfig,
  type DocxCompareOptions,
  type DocxCompareTarget,
  type DocxDiffClient,
  type DocxDiffController,
  type DocxDiffGeometry,
  type DocxDiffHost,
  type DocxDiffItem,
  type DocxDiffState,
  type DocxDiffStatus,
} from "./document-diff-helpers.js";

export type {
  DocxCompareOptions,
  DocxCompareTarget,
  DocxDiffClient,
  DocxDiffController,
  DocxDiffGeometry,
  DocxDiffHost,
  DocxDiffItem,
  DocxDiffState,
  DocxDiffStatus,
};

/**
 * Creates a controller managing a paginated DOCX comparison session bound to
 * the host document's current revision and layout.
 */
export async function createDocxDiffController(
  client: DocxDiffClient,
  host: DocxDiffHost,
  target: DocxCompareTarget,
  options?: DocxCompareOptions,
): Promise<DocxDiffController> {
  validateTarget(target);
  const initialConfig = mergeConfig(undefined, options);
  options?.signal?.throwIfAborted();

  const listeners = new Set<() => void>();
  let currentTarget: DocxCompareTarget = target;
  let currentConfig: CompareConfig = initialConfig;

  const initialSnapshot = host.snapshot();
  let boundDocumentId = initialSnapshot.documentId;
  let lastHostZoom = initialSnapshot.zoom;
  let lastLayoutId = host.layout().id;

  let closed = false;
  let closePromise: Promise<void> | undefined;
  let zooming = false;
  let requestEpoch = 0;
  let inflight: AbortController | undefined;
  let unsubscribeHost: (() => void) | undefined;

  let state: DocxDiffState = Object.freeze({
    status: "loading",
    ...RESET_DIFF_FIELDS,
    leftRevision: initialSnapshot.revision,
    limit: initialConfig.pageSize,
    error: null,
    zoom: initialSnapshot.zoom,
  });

  const isActive = (epoch: number, signal: AbortSignal): boolean =>
    !closed && epoch === requestEpoch && !signal.aborted;

  function updateState(patch: Partial<DocxDiffState>): void {
    state = Object.freeze({ ...state, ...patch });
    for (const listener of Array.from(listeners)) listener();
  }

  function abortInflight(): void {
    if (inflight) {
      inflight.abort();
      inflight = undefined;
    }
    requestEpoch += 1;
  }

  function beginRequest(externalSignal?: AbortSignal) {
    abortInflight();
    const controller = new AbortController();
    inflight = controller;
    const unlink = linkAbortSignal(controller, externalSignal);
    return { epoch: requestEpoch, controller, unlink };
  }

  function finishRequest(
    controller: AbortController,
    unlink: () => void,
  ): void {
    unlink();
    if (inflight === controller) inflight = undefined;
  }

  function markStale(): void {
    if (closed) return;
    abortInflight();
    if (
      state.status === "stale" &&
      state.stale &&
      state.activeGeometry === null &&
      state.error === null
    ) {
      return;
    }
    updateState({
      status: "stale",
      stale: true,
      activeGeometry: null,
      error: null,
    });
  }

  function checkFreshness(): boolean {
    if (closed) return false;
    const current = host.snapshot();
    if (
      current.documentId !== boundDocumentId ||
      current.revision !== state.leftRevision
    ) {
      markStale();
      return false;
    }
    return state.status !== "stale";
  }

  function onHostChange(): void {
    if (closed) return;
    const current = host.snapshot();
    if (
      current.documentId !== boundDocumentId ||
      current.revision !== state.leftRevision
    ) {
      markStale();
      return;
    }
    if (current.closed) {
      abortInflight();
      return;
    }
    if (zooming) return;

    const nextLayoutId = host.layout().id;
    const zoomChanged = current.zoom !== lastHostZoom;
    const layoutChanged = nextLayoutId !== lastLayoutId;
    if (!zoomChanged && !layoutChanged) return;
    lastHostZoom = current.zoom;
    lastLayoutId = nextLayoutId;

    if (state.status !== "ready" || state.diffId === null) {
      if (current.zoom !== state.zoom || state.activeGeometry !== null) {
        updateState({ zoom: current.zoom, activeGeometry: null });
      }
      return;
    }
    const activeItem = state.activeItem;
    const { epoch, controller, unlink } = beginRequest();
    updateState({ zoom: current.zoom, activeGeometry: null });
    if (activeItem) {
      void resolveGeometry(activeItem.id, epoch, controller.signal).finally(
        () => finishRequest(controller, unlink),
      );
    } else {
      finishRequest(controller, unlink);
    }
  }

  if (host.subscribe) unsubscribeHost = host.subscribe(onHostChange);

  async function fetchValidPage(
    diffId: string,
    offset: number,
    limit: number,
    epoch: number,
    signal: AbortSignal,
  ): Promise<ProtocolDiffPageResult | undefined> {
    let page: ProtocolDiffPageResult;
    try {
      page = await raceAbort(
        host.read(() =>
          client.execute({
            operation: "getDocxDiffPage",
            diffId,
            offset,
            limit,
          }),
        ),
        signal,
      );
    } catch (error) {
      if (!isActive(epoch, signal) || !checkFreshness()) return undefined;
      if (isDocumentErrorCode(error, "stale-revision")) {
        markStale();
        return undefined;
      }
      updateState({
        status: "error",
        activeGeometry: null,
        error: errorMessage(error),
      });
      throw error;
    }
    if (!isActive(epoch, signal)) return undefined;
    if (
      page.diffId !== diffId ||
      page.leftRevision !== state.leftRevision ||
      !checkFreshness()
    ) {
      markStale();
      return undefined;
    }
    return page;
  }

  function applyPageResult(
    page: ProtocolDiffPageResult,
    nextActiveIndex?: number,
  ): DocxDiffItem | null {
    const items = Object.freeze([...page.items]);
    let { activeIndex, activeItem, activeGeometry } = state;
    if (nextActiveIndex !== undefined) {
      activeIndex = nextActiveIndex;
      activeItem = items[nextActiveIndex - page.offset] ?? null;
      activeGeometry = null;
    } else if (
      activeIndex >= page.offset &&
      activeIndex < page.offset + items.length
    ) {
      const updated = items[activeIndex - page.offset] ?? null;
      if (updated && updated.id !== activeItem?.id) activeGeometry = null;
      activeItem = updated;
    }
    updateState({
      status: "ready",
      total: page.total,
      offset: page.offset,
      limit: page.limit,
      items,
      activeIndex,
      activeItem,
      activeGeometry,
      truncated: page.truncated,
      unrefinedRanges: Object.freeze([...page.unrefinedRanges]),
      error: null,
    });
    return activeItem;
  }

  async function resolveGeometry(
    itemId: string,
    epoch: number,
    signal: AbortSignal,
    retried = false,
  ): Promise<void> {
    if (!isActive(epoch, signal) || !checkFreshness() || state.diffId === null)
      return;
    const diffId = state.diffId;
    let requestedLayoutId = -1;
    try {
      const geometry = await raceAbort(
        host.read(
          async (): Promise<ProtocolDocxDiffGeometryResult | undefined> => {
            if (!checkFreshness()) return undefined;
            const layout = host.layout();
            requestedLayoutId = layout.id;
            lastLayoutId = layout.id;
            return client.execute({
              operation: "docxDiffGeometry",
              diffId,
              itemId,
              revision: state.leftRevision,
              layoutId: layout.id,
            });
          },
        ),
        signal,
      );
      if (!isActive(epoch, signal) || !checkFreshness() || !geometry) {
        return;
      }
      const latestLayoutId = host.layout().id;
      if (requestedLayoutId !== -1 && latestLayoutId !== requestedLayoutId) {
        if (!retried) await resolveGeometry(itemId, epoch, signal, true);
        return;
      }
      lastLayoutId = latestLayoutId;
      updateState({
        status: "ready",
        activeGeometry: freezeGeometry(geometry),
        error: null,
      });
    } catch (error) {
      if (!isActive(epoch, signal) || !checkFreshness()) return;
      if (isDocumentErrorCode(error, "stale-revision")) {
        markStale();
        return;
      }
      if (
        isDocumentErrorCode(error, "stale-layout") &&
        !retried &&
        host.layout().id !== requestedLayoutId
      ) {
        await resolveGeometry(itemId, epoch, signal, true);
        return;
      }
      updateState({
        status: "error",
        activeGeometry: null,
        error: errorMessage(error),
      });
    }
  }

  async function runCompare(
    nextTarget: DocxCompareTarget,
    nextConfig: CompareConfig,
    externalSignal: AbortSignal | undefined,
    isInitial: boolean,
  ): Promise<void> {
    externalSignal?.throwIfAborted();
    const previousDiffId = state.diffId;
    const { epoch, controller, unlink } = beginRequest(externalSignal);
    let createdDiffId: string | null = null;
    const snapshot = host.snapshot();
    boundDocumentId = snapshot.documentId;
    lastHostZoom = snapshot.zoom;
    lastLayoutId = host.layout().id;
    updateState({
      status: "loading",
      ...RESET_DIFF_FIELDS,
      leftRevision: snapshot.revision,
      limit: nextConfig.pageSize,
      error: null,
      zoom: snapshot.zoom,
    });

    const abortIfExternal = async (diffId: string | null): Promise<void> => {
      if (!externalSignal?.aborted) return;
      if (diffId !== null) await closeRemoteDiff(client, diffId);
      throw abortError(externalSignal);
    };

    try {
      if (previousDiffId !== null) {
        await closeRemoteDiff(client, previousDiffId);
        await abortIfExternal(null);
        if (!isActive(epoch, controller.signal)) return;
      }

      const compareRevision = host.snapshot().revision;
      const comparePromise = host.read(() =>
        client.execute(
          buildCompareRequest(compareRevision, nextTarget, nextConfig),
        ),
      );
      // Release the remote diff if this request is aborted or superseded after returning.
      comparePromise.then(
        (res) => {
          if (!isActive(epoch, controller.signal))
            void closeRemoteDiff(client, res.diffId);
        },
        () => {},
      );

      const result = await raceAbort(comparePromise, controller.signal);
      await abortIfExternal(result.diffId);
      if (!isActive(epoch, controller.signal)) {
        await closeRemoteDiff(client, result.diffId);
        return;
      }

      createdDiffId = result.diffId;
      const postSnap = host.snapshot();
      const staleAfterCompare =
        postSnap.documentId !== boundDocumentId ||
        postSnap.revision !== result.leftRevision;
      updateState({
        diffId: result.diffId,
        leftRevision: result.leftRevision,
        rightRevision: result.rightRevision,
        total: result.total,
        offset: 0,
        limit: nextConfig.pageSize,
        truncated: result.truncated,
        unrefinedRanges: Object.freeze([...result.unrefinedRanges]),
        stale: staleAfterCompare,
        status: staleAfterCompare
          ? "stale"
          : result.total === 0
            ? "ready"
            : "loading",
        error: null,
      });
      if (staleAfterCompare || result.total === 0) return;

      const page = await fetchValidPage(
        result.diffId,
        0,
        nextConfig.pageSize,
        epoch,
        controller.signal,
      );
      await abortIfExternal(result.diffId);
      if (!page) return;
      const firstItem = applyPageResult(
        page,
        page.items.length > 0 ? page.offset : -1,
      );
      if (firstItem) {
        await resolveGeometry(firstItem.id, epoch, controller.signal);
        await abortIfExternal(result.diffId);
      }
    } catch (error) {
      if (externalSignal?.aborted) {
        if (createdDiffId !== null)
          await closeRemoteDiff(client, createdDiffId);
        if (!isInitial && !closed) {
          updateState({
            status: "error",
            diffId: null,
            activeGeometry: null,
            error: errorMessage(error),
          });
        }
        throw abortError(externalSignal);
      }
      if (!isActive(epoch, controller.signal)) return;
      if (isDocumentErrorCode(error, "stale-revision") && !isInitial) {
        markStale();
        return;
      }
      if (createdDiffId !== null) await closeRemoteDiff(client, createdDiffId);
      updateState({
        status: "error",
        ...RESET_DIFF_FIELDS,
        error: errorMessage(error),
      });
      throw error;
    } finally {
      finishRequest(controller, unlink);
    }
  }

  async function loadPage(offset: number, limit?: number): Promise<void> {
    if (closed || !checkFreshness() || state.diffId === null) return;
    const validOffset = validateOffset(offset);
    const validLimit = validatePageSize(limit ?? state.limit);
    const diffId = state.diffId;
    const { epoch, controller, unlink } = beginRequest();
    updateState({ status: "loading", error: null });
    try {
      const page = await fetchValidPage(
        diffId,
        validOffset,
        validLimit,
        epoch,
        controller.signal,
      );
      if (page) applyPageResult(page);
    } finally {
      finishRequest(controller, unlink);
    }
  }

  async function goToIndex(
    index: number,
    epoch: number,
    signal: AbortSignal,
  ): Promise<void> {
    if (!Number.isInteger(index))
      throw new RangeError("Diff index must be an integer");
    if (state.total <= 0 || state.diffId === null) return;
    if (index < 0 || index >= state.total) {
      throw new RangeError(
        `Diff index ${index} is out of range [0, ${state.total - 1}]`,
      );
    }
    const localIndex = index - state.offset;
    let item =
      localIndex >= 0 && localIndex < state.items.length
        ? (state.items[localIndex] ?? null)
        : null;
    if (!item) {
      const targetOffset = Math.floor(index / state.limit) * state.limit;
      const page = await fetchValidPage(
        state.diffId,
        targetOffset,
        state.limit,
        epoch,
        signal,
      );
      if (!page) return;
      item = applyPageResult(page, index);
      if (!item) {
        const message = `Diff item not found at index ${index}`;
        updateState({ status: "error", activeGeometry: null, error: message });
        throw new Error(message);
      }
    } else {
      updateState({
        status: "ready",
        activeIndex: index,
        activeItem: item,
        activeGeometry: null,
        error: null,
      });
    }
    await resolveGeometry(item.id, epoch, signal);
  }

  async function goToId(
    id: string,
    epoch: number,
    signal: AbortSignal,
  ): Promise<void> {
    if (id.length === 0) throw new Error("Diff item id must not be empty");
    if (state.diffId === null) return;
    const diffId = state.diffId;
    const currentLocal = state.items.findIndex((entry) => entry.id === id);
    if (currentLocal >= 0) {
      const item = state.items[currentLocal];
      if (!item) return;
      updateState({
        status: "ready",
        activeIndex: state.offset + currentLocal,
        activeItem: item,
        activeGeometry: null,
        error: null,
      });
      await resolveGeometry(item.id, epoch, signal);
      return;
    }

    let foundIndex = -1;
    let matchedPage: ProtocolDiffPageResult | undefined;
    for (
      let scanOffset = 0;
      scanOffset < state.total;
      scanOffset += MAX_PAGE_SIZE
    ) {
      const page = await fetchValidPage(
        diffId,
        scanOffset,
        MAX_PAGE_SIZE,
        epoch,
        signal,
      );
      if (!page) return;
      const idx = page.items.findIndex((entry) => entry.id === id);
      if (idx >= 0) {
        foundIndex = page.offset + idx;
        matchedPage = page;
        break;
      }
      if (page.items.length === 0) break;
    }
    if (foundIndex < 0 || !matchedPage)
      throw new Error(`Unknown diff item id: ${id}`);

    const alignedOffset = Math.floor(foundIndex / state.limit) * state.limit;
    const alignedEnd = Math.min(alignedOffset + state.limit, matchedPage.total);
    let targetPage: ProtocolDiffPageResult | undefined;
    if (
      alignedOffset >= matchedPage.offset &&
      alignedEnd <= matchedPage.offset + matchedPage.items.length
    ) {
      const start = alignedOffset - matchedPage.offset;
      targetPage = {
        ...matchedPage,
        offset: alignedOffset,
        limit: state.limit,
        items: matchedPage.items.slice(start, start + state.limit),
      };
    } else {
      targetPage = await fetchValidPage(
        diffId,
        alignedOffset,
        state.limit,
        epoch,
        signal,
      );
      if (!targetPage) return;
    }
    const item = applyPageResult(targetPage, foundIndex);
    if (!item) throw new Error(`Unknown diff item id: ${id}`);
    await resolveGeometry(item.id, epoch, signal);
  }

  async function goTo(indexOrId: number | string): Promise<void> {
    if (closed || !checkFreshness() || state.diffId === null) return;
    const { epoch, controller, unlink } = beginRequest();
    try {
      if (typeof indexOrId === "number")
        await goToIndex(indexOrId, epoch, controller.signal);
      else await goToId(indexOrId, epoch, controller.signal);
    } catch (error) {
      if (!isActive(epoch, controller.signal)) return;
      if (isDocumentErrorCode(error, "stale-revision")) {
        markStale();
        return;
      }
      throw error;
    } finally {
      finishRequest(controller, unlink);
    }
  }

  async function step(delta: -1 | 1): Promise<void> {
    if (
      closed ||
      !checkFreshness() ||
      state.diffId === null ||
      state.total <= 0
    )
      return;
    const targetIndex =
      state.activeIndex < 0
        ? 0
        : Math.max(0, Math.min(state.activeIndex + delta, state.total - 1));
    if (targetIndex === state.activeIndex && state.activeGeometry !== null)
      return;
    await goTo(targetIndex);
  }

  async function setZoom(zoom: number): Promise<void> {
    const validZoom = validateZoom(zoom);
    if (closed) return;
    if (!checkFreshness() || state.diffId === null) {
      if (state.status === "stale")
        updateState({ zoom: validZoom, activeGeometry: null });
      return;
    }
    const { epoch, controller, unlink } = beginRequest();
    // Always invalidate cached pixel rects before changing zoom or layout.
    updateState({ zoom: validZoom, activeGeometry: null });
    if (host.setZoom) {
      zooming = true;
      try {
        await host.setZoom(validZoom);
      } catch (error) {
        if (!closed && epoch === requestEpoch) {
          const fallbackZoom = host.snapshot().zoom;
          lastHostZoom = fallbackZoom;
          updateState({ zoom: fallbackZoom, activeGeometry: null });
        }
        finishRequest(controller, unlink);
        throw error;
      } finally {
        zooming = false;
      }
    }
    try {
      if (!isActive(epoch, controller.signal) || !checkFreshness()) return;
      const snapshot = host.snapshot();
      lastHostZoom = snapshot.zoom;
      lastLayoutId = host.layout().id;
      const effectiveZoom = host.setZoom ? snapshot.zoom : validZoom;
      if (effectiveZoom !== state.zoom)
        updateState({ zoom: effectiveZoom, activeGeometry: null });
      if (state.activeItem)
        await resolveGeometry(state.activeItem.id, epoch, controller.signal);
    } finally {
      finishRequest(controller, unlink);
    }
  }

  async function recompute(
    nextTarget?: DocxCompareTarget,
    nextOptions?: DocxCompareOptions,
  ): Promise<void> {
    if (closed) throw new Error("Diff controller is closed");
    const resolvedTarget = nextTarget ?? currentTarget;
    validateTarget(resolvedTarget);
    const resolvedConfig = mergeConfig(currentConfig, nextOptions);
    currentTarget = resolvedTarget;
    currentConfig = resolvedConfig;
    await runCompare(
      resolvedTarget,
      resolvedConfig,
      nextOptions?.signal,
      false,
    );
  }

  function close(): Promise<void> {
    if (closePromise) return closePromise;
    closed = true;
    abortInflight();
    unsubscribeHost?.();
    unsubscribeHost = undefined;
    const idToClose = state.diffId;
    const restoreFocus = currentConfig.restoreFocus ?? host.restoreFocus;
    updateState({
      status: "closed",
      diffId: null,
      activeGeometry: null,
      stale: false,
      error: null,
    });
    listeners.clear();
    closePromise = (async () => {
      if (idToClose !== null) await closeRemoteDiff(client, idToClose);
      if (!host.snapshot().closed && restoreFocus) {
        try {
          restoreFocus();
        } catch {
          // Host input may already be unmounted or disposed.
        }
      }
    })();
    return closePromise;
  }

  try {
    await runCompare(target, initialConfig, options?.signal, true);
  } catch (error) {
    closed = true;
    abortInflight();
    unsubscribeHost?.();
    unsubscribeHost = undefined;
    listeners.clear();
    throw error;
  }

  return {
    getState: () => state,
    subscribe(listener: () => void): () => void {
      if (closed) return () => {};
      listeners.add(listener);
      return () => {
        listeners.delete(listener);
      };
    },
    loadPage,
    next: () => step(1),
    previous: () => step(-1),
    goTo,
    setZoom,
    recompute,
    close,
  };
}
