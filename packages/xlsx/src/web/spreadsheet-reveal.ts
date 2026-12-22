import type {
  DocumentLocation,
  RevealResult,
  XlsxDocumentLocation,
} from "@wasmoffice/wasm/inspect";
import {
  resolveEffectiveRevealViewPolicy,
  resolveRevealHostPolicy,
  validateRevealLocation,
  type RevealOptions,
  type RevealValidationContext,
} from "@wasmoffice/web-core/reveal";
import type { XlsxViewport } from "../core/xlsx.js";
import {
  collectPreviousSelection,
  computeCellHighlightRects,
  hasVisibleIntersection,
  isTargetUnclipped,
  matchingVisibleCells,
  nextScrollAdjustment,
  probeViewport,
  resolveCellTarget,
  type ActiveXlsxReveal,
  type XlsxRevealHost,
} from "./spreadsheet-reveal-geometry.js";

export type { XlsxRevealHost } from "./spreadsheet-reveal-geometry.js";

const abortSentinel = Symbol("xlsx-reveal-aborted");

export class XlsxRevealController {
  private active: ActiveXlsxReveal | undefined;
  private committedGeneration = 0;
  private disposed = false;

  constructor(private readonly host: XlsxRevealHost) {}

  private buildContext(): RevealValidationContext {
    const snapshot = this.host.snapshot();
    return {
      format: "xlsx",
      contentVersion: this.host.contentVersion(),
      sessionId: String(snapshot.documentId),
      revision: snapshot.revision,
      initialRevision: this.host.initialRevision(),
      recoveredFromJournal: this.host.recoveredFromJournal(),
      dirty: snapshot.modified,
      ...resolveRevealHostPolicy(this.host.revealPolicy()),
    };
  }

  sync(): void {
    const active = this.active;
    if (!active || this.disposed || this.host.signal.aborted) return;
    const overlay = this.host.overlay();
    if (!overlay.isActive && active.showing) {
      this.active = undefined;
      return;
    }
    const state = this.host.state();
    const layout = this.host.layout();
    if (
      state.revision !== active.revision ||
      state.sheet !== active.sheetId ||
      !layout
    ) {
      this.active = undefined;
      overlay.clear(false);
      return;
    }
    const { rects } = computeCellHighlightRects(
      layout,
      active.target,
      this.host.scale(),
      this.host.target.surface.canvas,
      this.host.container,
    );
    active.showing = rects.length > 0;
    overlay.updateRects(rects);
  }

  onPolicyChange(): void {
    const active = this.active;
    if (!active || this.disposed || this.host.signal.aborted) return;
    if (validateRevealLocation(active.location, this.buildContext()) !== null) {
      this.active = undefined;
      this.host.overlay().clear(false);
    }
  }

  async reveal(
    location: DocumentLocation,
    options?: RevealOptions,
  ): Promise<RevealResult> {
    this.host.assertOpen();
    if (this.disposed) throw new Error("Editor is disposed");
    const preContext = this.buildContext();
    const validationError = validateRevealLocation(location, preContext);
    if (validationError) return validationError;

    const callerSignal = options?.signal;
    const combinedSignal = callerSignal
      ? AbortSignal.any([this.host.signal, callerSignal])
      : this.host.signal;
    combinedSignal.throwIfAborted();

    const xlsxLocation = location as XlsxDocumentLocation;
    const target = resolveCellTarget(xlsxLocation.anchor);
    if (!target) {
      return {
        status: "not-found",
        reason: "Target XLSX cell anchor not found",
      };
    }

    const generation = this.host.nextGeneration();
    const result = await this.host.read(
      async (): Promise<RevealResult | typeof abortSentinel> => {
        let rollback: (() => Promise<void>) | undefined;
        try {
          combinedSignal.throwIfAborted();
          if (this.disposed || generation !== this.host.generation()) {
            return {
              status: "stale",
              reason: "Superseded by a newer reveal request",
              location,
            };
          }

          const queuedContext = this.buildContext();
          const queuedError = validateRevealLocation(location, queuedContext);
          if (queuedError) return queuedError;
          const effective = resolveEffectiveRevealViewPolicy(
            xlsxLocation.viewPolicy,
            queuedContext,
          );

          const latestState = this.host.state();
          const sheetInfo = latestState.sheets.find(
            (s) => s.id === target.sheetId,
          );
          if (!sheetInfo) {
            return {
              status: "not-found",
              reason: "Target worksheet not found",
            };
          }
          if (sheetInfo.state !== "visible" && !effective.includeHidden) {
            return {
              status: "forbidden",
              reason: "Target worksheet is hidden",
              location,
            };
          }
          if (sheetInfo.kind === "chartsheet") {
            return {
              status: "unsupported",
              reason: "Chart sheets do not support cell reveal",
              location,
            };
          }

          const switchingSheet = latestState.sheet !== target.sheetId;
          if (switchingSheet && this.host.snapshot().draft) {
            return {
              status: "unsupported",
              reason:
                "Finish or cancel the active cell draft before revealing another sheet",
              location,
            };
          }

          if (this.host.client.isRangeBacked() && !this.host.client.readOnly) {
            await this.host.client.execute({
              operation: "extractXlsxRows",
              sheetId: target.sheetId,
              startRow: target.topRow,
              startCol: target.leftCol,
              batchSize: 1,
              sparse: true,
              allowHidden: effective.includeHidden,
            });
            combinedSignal.throwIfAborted();
            if (this.disposed || generation !== this.host.generation()) {
              return {
                status: "stale",
                reason: "Superseded by a newer reveal request",
                location,
              };
            }
          }

          const targetQuery =
            latestState.sheet === target.sheetId
              ? latestState
              : await this.host.client.execute({
                  operation: "queryXlsx",
                  sheet: target.sheetId,
                });
          combinedSignal.throwIfAborted();
          if (this.disposed || generation !== this.host.generation()) {
            return {
              status: "stale",
              reason: "Superseded by a newer reveal request",
              location,
            };
          }

          const prevState = this.host.state();
          const prevLayout = this.host.layout();
          const prevSheet = prevState.sheet;
          const prevRevision = prevState.revision;
          const prevSelection = collectPreviousSelection(prevState);
          const prevZoom = this.host.target.surface.sheetZoom(prevState);
          const prevScrollX = prevLayout?.scrollX ?? 0;
          const prevScrollY = prevLayout?.scrollY ?? 0;
          let didProbeCoreGrid = false;
          let didMutateCoreSelection = false;
          let selectedRevision = prevRevision;
          rollback = async (): Promise<void> => {
            if (
              (!didProbeCoreGrid && !didMutateCoreSelection) ||
              this.disposed ||
              this.host.signal.aborted ||
              this.committedGeneration > generation
            )
              return;
            const restoreSel = didMutateCoreSelection;
            didProbeCoreGrid = false;
            didMutateCoreSelection = false;
            const live = this.host.state();
            if (
              live.revision !== prevRevision &&
              live.revision !== selectedRevision
            )
              return;
            try {
              let restored = prevState;
              if (restoreSel) {
                restored = await this.host.client.execute({
                  operation: "selectXlsx",
                  revision: selectedRevision,
                  sheet: prevSheet,
                  range: prevSelection.areas[prevSelection.areas.length - 1]!,
                  exactAreas: prevSelection.areas,
                  exactAnchor: prevSelection.anchor,
                  exactFocus: prevSelection.focus,
                  ...(prevSelection.endpoints !== undefined
                    ? { exactEndpoints: prevSelection.endpoints }
                    : {}),
                });
              }
              const vp = await probeViewport(
                this.host,
                restored,
                prevScrollX,
                prevScrollY,
                prevZoom,
                undefined,
              );
              if (restored.hasDrawing || targetQuery.hasDrawing) {
                await this.host.target.surface.prepare(
                  this.host.client,
                  restored.revision,
                  restored.hasDrawing ? [restored.sheet] : [],
                  this.host.profile,
                  undefined,
                  vp.zoom,
                );
              }
              await this.host.commitViewport(restored, vp.layout, vp.zoom);
            } catch {
              /* Best-effort rollback if core moved ahead of UI. */
            }
          };

          const existingLayout = prevLayout;
          const alreadyVisible =
            !switchingSheet &&
            existingLayout !== undefined &&
            isTargetUnclipped(existingLayout, target);

          let finalLayout = existingLayout;
          let preparedViewport:
            { layout: XlsxViewport; zoom: number } | undefined;
          if (!alreadyVisible || !finalLayout) {
            const defaultRowH = targetQuery.dimensions.rowHeight ?? 15;
            const defaultColW = targetQuery.dimensions.columnWidth ?? 64;
            const requestedZoom =
              this.host.target.surface.sheetZoom(targetQuery);
            let scrollY =
              target.topRow <= targetQuery.frozen.rows
                ? 0
                : Math.max(
                    0,
                    (target.topRow - targetQuery.frozen.rows - 2) * defaultRowH,
                  );
            let scrollX =
              target.leftCol <= targetQuery.frozen.columns
                ? 0
                : Math.max(
                    0,
                    (target.leftCol - targetQuery.frozen.columns - 2) *
                      defaultColW,
                  );
            if (!switchingSheet && existingLayout) {
              const visible = matchingVisibleCells(existingLayout, target);
              if (visible.length > 0) {
                scrollX = existingLayout.scrollX;
                scrollY = existingLayout.scrollY;
              }
            }

            let probeZoom = requestedZoom;
            let probeLayout: XlsxViewport | undefined;
            for (let step = 0; step < 6; step++) {
              didProbeCoreGrid = true;
              const probed = await probeViewport(
                this.host,
                targetQuery,
                scrollX,
                scrollY,
                probeZoom,
                combinedSignal,
              );
              combinedSignal.throwIfAborted();
              if (this.disposed || generation !== this.host.generation()) {
                await rollback();
                return {
                  status: "stale",
                  reason: "Superseded by a newer reveal request",
                  location,
                };
              }
              probeLayout = probed.layout;
              probeZoom = probed.zoom;
              if (isTargetUnclipped(probeLayout, target)) break;
              const adj = nextScrollAdjustment(
                probeLayout,
                targetQuery,
                target,
              );
              if (!adj) break;
              scrollX = adj.scrollX;
              scrollY = adj.scrollY;
            }

            if (!probeLayout || !hasVisibleIntersection(probeLayout, target)) {
              await rollback();
              return {
                status: "not-found",
                reason: "Target cell is not visible",
              };
            }

            await this.host.target.surface.prepare(
              this.host.client,
              targetQuery.revision,
              targetQuery.hasDrawing ? [targetQuery.sheet] : [],
              this.host.profile,
              combinedSignal,
              probeZoom,
            );
            combinedSignal.throwIfAborted();
            if (this.disposed || generation !== this.host.generation()) {
              await rollback();
              return {
                status: "stale",
                reason: "Superseded by a newer reveal request",
                location,
              };
            }
            preparedViewport = { layout: probeLayout, zoom: probeZoom };
            finalLayout = probeLayout;
          } else if (!hasVisibleIntersection(finalLayout, target)) {
            return {
              status: "not-found",
              reason: "Target cell is not visible",
            };
          }

          const preCommitError = validateRevealLocation(
            location,
            this.buildContext(),
          );
          if (preCommitError) {
            await rollback();
            return preCommitError;
          }
          if (this.disposed || combinedSignal.aborted) {
            await rollback();
            return abortSentinel;
          }
          if (generation !== this.host.generation()) {
            await rollback();
            return {
              status: "stale",
              reason: "Superseded by a newer reveal request",
              location,
            };
          }

          let committedQuery = targetQuery;
          if (this.host.state().sheet !== target.sheetId) {
            if (this.host.snapshot().draft) {
              await rollback();
              return {
                status: "unsupported",
                reason:
                  "Finish or cancel the active cell draft before revealing another sheet",
                location,
              };
            }
            if (this.disposed || combinedSignal.aborted) {
              await rollback();
              return abortSentinel;
            }
            if (generation !== this.host.generation()) {
              await rollback();
              return {
                status: "stale",
                reason: "Superseded by a newer reveal request",
                location,
              };
            }
            didMutateCoreSelection = true;
            const selected = await this.host.client.execute({
              operation: "selectXlsx",
              revision: targetQuery.revision,
              sheet: target.sheetId,
              range: target.label,
            });
            selectedRevision = selected.revision;
            if (this.disposed || combinedSignal.aborted) {
              await rollback();
              return abortSentinel;
            }
            if (generation !== this.host.generation()) {
              await rollback();
              return {
                status: "stale",
                reason: "Superseded by a newer reveal request",
                location,
              };
            }
            committedQuery = selected;
          }

          if (preparedViewport) {
            await this.host.commitViewport(
              committedQuery,
              preparedViewport.layout,
              preparedViewport.zoom,
            );
            if (this.disposed || combinedSignal.aborted) {
              await rollback();
              return abortSentinel;
            }
            if (generation !== this.host.generation()) {
              await rollback();
              return {
                status: "stale",
                reason: "Superseded by a newer reveal request",
                location,
              };
            }
            finalLayout = this.host.layout() ?? preparedViewport.layout;
          }

          const { rects, display } = computeCellHighlightRects(
            finalLayout,
            target,
            this.host.scale(),
            this.host.target.surface.canvas,
            this.host.container,
          );
          if (rects.length === 0) {
            await rollback();
            return {
              status: "not-found",
              reason: "Target cell is not visible",
            };
          }

          if (this.disposed || combinedSignal.aborted) {
            await rollback();
            return abortSentinel;
          }
          if (generation !== this.host.generation()) {
            await rollback();
            return {
              status: "stale",
              reason: "Superseded by a newer reveal request",
              location,
            };
          }
          const finalPolicyError = validateRevealLocation(
            location,
            this.buildContext(),
          );
          if (finalPolicyError) {
            await rollback();
            return finalPolicyError;
          }

          didProbeCoreGrid = false;
          didMutateCoreSelection = false;
          this.committedGeneration = generation;
          const overlay = this.host.overlay();
          if (options?.highlight !== false) {
            const announcement = display
              ? `Revealed ${sheetInfo.name}!${target.label}: ${display.slice(0, 120)}`
              : `Revealed ${sheetInfo.name}!${target.label}`;
            this.active = {
              revision: committedQuery.revision,
              location: xlsxLocation,
              sheetId: target.sheetId,
              target,
              showing: true,
            };
            overlay.show(rects, announcement);
          } else {
            this.active = undefined;
            overlay.clear(false);
          }

          return { status: "revealed", location };
        } catch (error) {
          await rollback?.();
          if (combinedSignal.aborted || this.disposed) return abortSentinel;
          throw error;
        }
      },
    );

    if (result === abortSentinel) {
      callerSignal?.throwIfAborted();
      throw new DOMException("Aborted", "AbortError");
    }
    return result;
  }

  dispose(): void {
    this.disposed = true;
    this.active = undefined;
  }
}
