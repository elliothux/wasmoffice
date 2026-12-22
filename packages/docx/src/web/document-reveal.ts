import type {
  DocumentLocation,
  DocxDocumentLocation,
  RevealResult,
} from "@wasmoffice/wasm/inspect";
import {
  resolveEffectiveRevealViewPolicy,
  resolveRevealHostPolicy,
  validateRevealLocation,
  type RevealOptions,
  type RevealValidationContext,
} from "@wasmoffice/web-core/reveal";
import {
  checkAnchorPartPolicy,
  checkBlockPolicy,
  computeLineHighlightRects,
  isValidDocxAnchor,
  matchSemanticParagraph,
  resolveAnchorBlock,
  resolveDocxGeometry,
  scrollDocxTargetIntoView,
  toContainerHighlightRects,
  type ActiveDocxReveal,
  type DocxRevealHost,
} from "./document-reveal-geometry.js";

export type { DocxRevealHost } from "./document-reveal-geometry.js";

const abortSentinel = Symbol("docx-reveal-aborted");

export class DocxRevealController {
  private active: ActiveDocxReveal | undefined;
  private scrollBound = false;
  private committedGeneration = 0;
  private disposed = false;

  constructor(private readonly host: DocxRevealHost) {}

  private buildContext(): RevealValidationContext {
    const snapshot = this.host.snapshot();
    return {
      format: "docx",
      contentVersion: this.host.contentVersion(),
      sessionId: String(snapshot.documentId),
      revision: snapshot.revision,
      initialRevision: this.host.initialRevision(),
      recoveredFromJournal: this.host.recoveredFromJournal(),
      dirty: snapshot.modified,
      ...resolveRevealHostPolicy(this.host.revealPolicy()),
    };
  }

  private ensureScrollListener(): void {
    if (this.scrollBound || this.disposed || this.host.signal.aborted) return;
    this.scrollBound = true;
    this.host.viewport.addEventListener(
      "scroll",
      () => this.syncPositionOnly(),
      {
        signal: this.host.signal,
        passive: true,
      },
    );
  }

  private syncPositionOnly(): void {
    const active = this.active;
    if (!active || this.disposed || this.host.signal.aborted) return;
    const overlay = this.host.overlay();
    if (!overlay.isActive && active.showing) {
      this.active = undefined;
      return;
    }
    if (this.host.snapshot().revision !== active.revision) {
      this.active = undefined;
      overlay.clear(false);
      return;
    }
    if (this.host.page() !== active.targetPage) {
      active.showing = false;
      overlay.clear(false);
      return;
    }
    const scaled = toContainerHighlightRects(
      active.rects,
      this.host.page(),
      this.host.cssScale(),
      this.host.surface.canvas,
      this.host.viewport,
      this.host.container,
    );
    active.showing = scaled.length > 0;
    overlay.updateRects(scaled);
  }

  sync(): void {
    const active = this.active;
    if (!active || this.disposed || this.host.signal.aborted) return;
    const overlay = this.host.overlay();
    if (!overlay.isActive && active.showing) {
      this.active = undefined;
      return;
    }
    if (this.host.snapshot().revision !== active.revision) {
      this.active = undefined;
      overlay.clear(false);
      return;
    }
    const layout = this.host.layout();
    if (layout.id !== active.layoutId) {
      active.layoutId = layout.id;
      const para = matchSemanticParagraph(layout, active.resolution);
      if (para) {
        const targetText =
          active.resolution.block.kind === "image" &&
          active.resolution.previousBlock
            ? active.resolution.previousBlock.text
            : active.resolution.block.text;
        const startUtf16 =
          active.resolution.block.kind === "image"
            ? 0
            : active.anchor.startUtf16;
        const endUtf16 =
          active.resolution.block.kind === "image"
            ? targetText.length
            : active.anchor.endUtf16;
        const nextRects = computeLineHighlightRects(
          para,
          startUtf16,
          endUtf16,
          targetText,
        );
        if (nextRects.length > 0) {
          active.rects = nextRects;
          active.targetPage = nextRects[0]!.page;
        } else {
          this.active = undefined;
          overlay.clear(false);
          return;
        }
      }
      if (active.selection) {
        const captureRevision = active.revision;
        const captureGeneration = this.host.generation();
        void this.host.client
          .execute({
            operation: "selectionGeometry",
            layoutId: layout.id,
            selection: active.selection,
          })
          .then((geometry) => {
            if (
              this.disposed ||
              this.host.signal.aborted ||
              this.active !== active ||
              this.host.snapshot().revision !== captureRevision ||
              this.host.generation() !== captureGeneration ||
              this.host.layout().id !== layout.id ||
              geometry.rects.length === 0
            ) {
              return;
            }
            active.rects = geometry.rects;
            active.targetPage = geometry.rects[0]!.page;
            this.syncPositionOnly();
          })
          .catch(() => {});
      }
    }
    this.syncPositionOnly();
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
    const preError = validateRevealLocation(location, preContext);
    if (preError) return preError;

    const callerSignal = options?.signal;
    const combinedSignal = callerSignal
      ? AbortSignal.any([this.host.signal, callerSignal])
      : this.host.signal;
    combinedSignal.throwIfAborted();

    const docxLocation = location as DocxDocumentLocation;
    const anchor = docxLocation.anchor;
    if (!isValidDocxAnchor(anchor)) {
      return { status: "not-found", reason: "Target DOCX anchor not found" };
    }
    const preEffective = resolveEffectiveRevealViewPolicy(
      docxLocation.viewPolicy,
      preContext,
    );
    const prePartError = checkAnchorPartPolicy(
      anchor,
      preEffective,
      docxLocation,
    );
    if (prePartError) return prePartError;

    const generation = this.host.nextGeneration();
    const result = await this.host.read(
      async (): Promise<RevealResult | typeof abortSentinel> => {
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
            docxLocation.viewPolicy,
            queuedContext,
          );
          const partError = checkAnchorPartPolicy(
            anchor,
            effective,
            docxLocation,
          );
          if (partError) return partError;

          const resolution = await resolveAnchorBlock(
            this.host,
            anchor,
            effective,
            generation,
            combinedSignal,
          );
          if (this.disposed || generation !== this.host.generation()) {
            return {
              status: "stale",
              reason: "Superseded by a newer reveal request",
              location,
            };
          }
          if (!resolution) {
            return {
              status: "not-found",
              reason: "Target DOCX anchor not found",
            };
          }
          const policyFailure = checkBlockPolicy(
            resolution.block,
            effective,
            docxLocation,
          );
          if (policyFailure) return policyFailure;
          if (anchor.endUtf16 > resolution.block.text.length) {
            return {
              status: "not-found",
              reason: "Target DOCX anchor not found",
            };
          }

          const currentLayout = this.host.layout();
          const currentSnapshot = this.host.snapshot();
          const resolved = await resolveDocxGeometry(
            this.host,
            currentLayout,
            resolution,
            anchor,
            currentSnapshot.revision,
            combinedSignal,
            generation,
          );
          if (this.disposed || generation !== this.host.generation()) {
            return {
              status: "stale",
              reason: "Superseded by a newer reveal request",
              location,
            };
          }
          if (!resolved || resolved.rects.length === 0) {
            return {
              status: "not-found",
              reason: "Target DOCX anchor not found",
            };
          }

          const commitCheck = validateRevealLocation(
            location,
            this.buildContext(),
          );
          if (commitCheck) return commitCheck;

          const targetPage = resolved.rects[0]!.page;
          const prevPage = this.host.page();
          const switchedPage = prevPage !== targetPage;
          let didSwitchPage = false;
          const rollbackPage = async (): Promise<void> => {
            if (
              !didSwitchPage ||
              this.disposed ||
              this.committedGeneration > generation ||
              this.host.page() !== targetPage
            ) {
              return;
            }
            didSwitchPage = false;
            await this.host.showPage(prevPage).catch(() => {});
          };
          if (switchedPage || this.host.layoutDirty()) {
            if (this.disposed || combinedSignal.aborted) return abortSentinel;
            if (generation !== this.host.generation()) {
              return {
                status: "stale",
                reason: "Superseded by a newer reveal request",
                location,
              };
            }
            try {
              await this.host.showPage(targetPage);
              didSwitchPage = switchedPage;
            } catch (error) {
              if (switchedPage && this.host.page() === targetPage) {
                didSwitchPage = true;
                await rollbackPage();
              }
              throw error;
            }
            if (combinedSignal.aborted) {
              await rollbackPage();
              return abortSentinel;
            }
            if (this.disposed || generation !== this.host.generation()) {
              await rollbackPage();
              return {
                status: "stale",
                reason: "Superseded by a newer reveal request",
                location,
              };
            }
            const postPageCheck = validateRevealLocation(
              location,
              this.buildContext(),
            );
            if (postPageCheck) {
              await rollbackPage();
              return postPageCheck;
            }
          }

          if (this.disposed || combinedSignal.aborted) {
            await rollbackPage();
            return abortSentinel;
          }
          if (generation !== this.host.generation()) {
            await rollbackPage();
            return {
              status: "stale",
              reason: "Superseded by a newer reveal request",
              location,
            };
          }

          const scaled = toContainerHighlightRects(
            resolved.rects,
            this.host.page(),
            this.host.cssScale(),
            this.host.surface.canvas,
            this.host.viewport,
            this.host.container,
          );
          if (options?.highlight !== false && scaled.length === 0) {
            await rollbackPage();
            return {
              status: "not-found",
              reason: "Target DOCX anchor is not visible on the rendered page",
            };
          }

          scrollDocxTargetIntoView(
            resolved.rects[0]!,
            this.host.cssScale(),
            this.host.surface.canvas,
            this.host.viewport,
          );

          const postScrollScaled = toContainerHighlightRects(
            resolved.rects,
            this.host.page(),
            this.host.cssScale(),
            this.host.surface.canvas,
            this.host.viewport,
            this.host.container,
          );

          if (
            this.disposed ||
            combinedSignal.aborted ||
            generation !== this.host.generation()
          ) {
            await rollbackPage();
            return abortSentinel;
          }

          this.committedGeneration = generation;
          const overlay = this.host.overlay();
          if (options?.highlight !== false) {
            this.ensureScrollListener();
            const excerpt =
              resolution.block.text
                .slice(anchor.startUtf16, anchor.endUtf16)
                .trim() || resolution.block.text.trim();
            const announcement = excerpt
              ? `Revealed on page ${targetPage + 1}: ${excerpt.slice(0, 120)}`
              : `Revealed on page ${targetPage + 1}`;
            this.active = {
              revision: currentSnapshot.revision,
              location: docxLocation,
              anchor,
              resolution,
              selection: resolved.selection,
              layoutId: this.host.layout().id,
              rects: resolved.rects,
              targetPage,
              showing: postScrollScaled.length > 0,
            };
            overlay.show(postScrollScaled, announcement);
          } else {
            this.active = undefined;
            overlay.clear(false);
          }

          return { status: "revealed", location };
        } catch (error) {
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
