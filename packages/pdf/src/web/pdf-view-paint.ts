import { frameScene, type FramePresentation } from "@wasmoffice/web-core/frame";
import { closeSurfaceBitmaps } from "@wasmoffice/web-core/image";
import type { PdfFramePresentation } from "../core/pdf-frame.js";
import type { PdfLayout, PdfQuery, PdfSelection } from "../core/pdf.js";
import type { PdfBitmapCache } from "./pdf-bitmap-cache.js";
import type { PdfCanvas } from "./pdf-canvas.js";
import type { PdfReading, ReadingPage } from "./pdf-reading.js";
import { layoutState } from "./pdf-viewer-state.js";
import type { PdfClient } from "./pdf.js";

export interface PdfViewPaintHost {
  readonly client: PdfClient;
  readonly profile: Record<string, string>;
  readonly singleBitmapCache: PdfBitmapCache;
  readonly semantics: HTMLElement;
  reading(): PdfReading | undefined;
  surface(): PdfCanvas;
  isStopped(): boolean;
  autoZoom(): boolean;
  state(): PdfQuery;
  setState(value: PdfQuery): void;
  layout(): PdfLayout | undefined;
  setLayout(value: PdfLayout | undefined): void;
  scale(): number;
  setScale(value: number): void;
  zoom(): number;
  setZoom(value: number): void;
  selection(): { anchor: number; focus: number };
  hasRangeSelection(): boolean;
  fittedZoom(): number;
  clearInteraction(): void;
  useReadingPage(page: ReadingPage): void;
  paintReadingPage(page: ReadingPage, selected?: boolean): Promise<void>;
  restoreReadingSelection(
    hadRange: boolean,
    prevSelection: { anchor: number; focus: number },
  ): Promise<void>;
  updateSelection(anchor?: number, focus?: number): Promise<PdfSelection>;
  onCommittedView(diagnostics: readonly string[]): void;
  viewFailed(page: string, error: unknown): void;
}

export async function paintPdfView(
  host: PdfViewPaintHost,
  page = host.state().page,
  navigate = true,
  presentation?: FramePresentation<PdfFramePresentation>,
  initial = false,
  rethrow = false,
  shouldRun?: () => boolean,
  onCommit?: () => void,
): Promise<void> {
  const shouldAbort = () =>
    host.isStopped() || (shouldRun !== undefined && !shouldRun());
  if (shouldRun && !shouldRun()) return;
  if (!shouldRun) host.clearInteraction();
  let releaseOnError: (() => Promise<void>) | undefined;
  try {
    const frame = presentation && frameScene(presentation);
    const reading = host.reading();
    if (reading) {
      const nextZoom = host.autoZoom() ? host.fittedZoom() : host.zoom();
      if (!shouldRun) {
        host.setZoom(nextZoom);
        const ready = frame
          ? await reading.updateFrame(
              host.state(),
              page,
              nextZoom,
              navigate,
              frame,
            )
          : await reading.update(host.state(), page, nextZoom, navigate);
        return await host.paintReadingPage(ready, frame !== undefined);
      }
      const prevPage = host.state().page;
      const prevReading = reading.get(prevPage);
      const prevSel = host.selection();
      const hadRange = host.hasRangeSelection();
      const restore = async () => {
        const current = host.reading()?.get(prevPage);
        if (!prevReading || !current || current.surface === prevReading.surface)
          return;
        host.useReadingPage(current);
        await host.restoreReadingSelection(hadRange, prevSel);
      };
      releaseOnError = restore;
      const candidate = await reading.prepareCandidate(
        host.state(),
        page,
        nextZoom,
        navigate,
        shouldAbort,
        frame,
      );
      if (!candidate || shouldAbort()) {
        await candidate?.rollback();
        await restore();
        return;
      }
      releaseOnError = undefined;
      candidate.commit();
      host.clearInteraction();
      host.setZoom(nextZoom);
      onCommit?.();
      return await host.paintReadingPage(candidate.page, frame !== undefined);
    }
    const previous = host.layout();
    const surface = host.surface();
    if (!shouldRun && previous && previous.page !== page)
      await surface.releasePage(
        host.client,
        previous,
        host.state().revision,
        host.zoom(),
        host.scale(),
        host.singleBitmapCache,
      );
    const layout =
      frame?.layout ??
      (await host.client.execute({
        operation: "renderPdfPage",
        revision: host.state().revision,
        page,
        profile: host.profile,
        ...(shouldRun ? { activate: false, reuse: true } : {}),
      }));
    let candidateId: number | undefined =
      !previous || layout.id !== previous.id ? layout.id : undefined;
    const releaseCandidate = async (): Promise<void> => {
      if (frame) closeSurfaceBitmaps(frame.bitmaps);
      if (candidateId === undefined) return;
      const id = candidateId;
      candidateId = undefined;
      await host.client
        .execute({ operation: "releasePdfView", layoutId: id })
        .catch(() => {});
    };
    let restoreCanvas: (() => Promise<void>) | undefined;
    if (shouldRun)
      releaseOnError = async () => {
        await restoreCanvas?.();
        await releaseCandidate();
      };
    if (shouldAbort()) {
      if (shouldRun) await releaseCandidate();
      else if (frame) closeSurfaceBitmaps(frame.bitmaps);
      return;
    }
    const prevState = host.state();
    const prevLayout = host.layout();
    const prevZoom = host.zoom();
    const prevScale = host.scale();
    const prevSelection = host.selection();
    const prevCacheKey =
      shouldRun &&
      previous &&
      previous.page !== page &&
      previous.images.length &&
      previous.revision === prevState.revision
        ? host.singleBitmapCache.key(
            prevState.revision,
            previous.page,
            prevZoom,
            window.devicePixelRatio,
          )
        : undefined;
    if (prevCacheKey)
      host.singleBitmapCache.store(prevCacheKey, surface.canvas, prevScale);
    host.setLayout(layout);
    const nextZoom = host.autoZoom() ? host.fittedZoom() : host.zoom();
    if (shouldRun) host.setLayout(prevLayout);
    else {
      host.setState(layoutState(host.state(), layout));
      host.setZoom(nextZoom);
    }
    const scale = await surface.paintPage(
      host.client,
      layout,
      nextZoom,
      host.singleBitmapCache,
      shouldAbort,
      frame?.bitmaps,
    );
    if (shouldRun && scale !== undefined && previous)
      restoreCanvas = async () => {
        const saved = prevCacheKey && host.singleBitmapCache.get(prevCacheKey);
        if (saved) surface.blitCached(saved);
        else if (!previous.images.length) surface.draw(previous, 0, prevZoom);
        if (prevSelection.anchor !== prevSelection.focus)
          await host.updateSelection().catch(() => {});
      };
    if (scale === undefined || (shouldRun && shouldAbort())) {
      if (shouldRun) {
        await restoreCanvas?.();
        await releaseCandidate();
      }
      return;
    }
    const committedLayout = shouldRun
      ? await host.client.execute({
          operation: "renderPdfPage",
          revision: prevState.revision,
          page,
          profile: host.profile,
          activate: true,
          reuse: true,
        })
      : layout;
    releaseOnError = undefined;
    candidateId = undefined;
    if (shouldRun && host.isStopped()) return;
    if (shouldRun) {
      host.clearInteraction();
      host.setZoom(nextZoom);
    }
    const nextState = layoutState(prevState, committedLayout);
    host.setState(nextState);
    host.setLayout(committedLayout);
    host.setScale(scale);
    onCommit?.();
    host.semantics.textContent = committedLayout.text;
    host.onCommittedView([
      ...new Set([...nextState.diagnostics, ...committedLayout.diagnostics]),
    ]);
    if (shouldRun && previous && previous.page !== page)
      await host.client
        .execute({ operation: "releasePdfView", layoutId: previous.id })
        .catch(() => {});
  } catch (error) {
    await releaseOnError?.();
    if (shouldRun) {
      if (shouldAbort()) return;
      throw error;
    }
    if (initial) throw error;
    host.viewFailed(page, error);
    if (rethrow) throw error;
  }
}
