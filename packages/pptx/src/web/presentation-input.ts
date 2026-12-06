import {
  NativeTextInput,
  type NativeInputHost,
} from "@open-document/web-core/text-input";
import { pptxTextFrameUnits } from "@open-document/wasm/engine-source";
import type { PptxQuery } from "../core/pptx.js";
import type { PptxClient } from "./pptx.js";

/** Presentation positions and composition candidates stay in the format core. */
export class PresentationInput extends NativeTextInput<PptxQuery> {
  private pendingSelection: Promise<void> | undefined;

  constructor(
    private readonly target: HTMLTextAreaElement,
    signal: AbortSignal,
    client: PptxClient,
    host: Omit<NativeInputHost<PptxQuery>, "limit">,
    layoutId: () => number,
    profile: Record<string, string>,
  ) {
    const textSelected = () => {
      const state = host.state();
      return state.selection.mode === "text" && !state.readOnlyReason;
    };
    super(
      target,
      signal,
      {
        async begin(revision) {
          const state = await client.execute({
            operation: "beginPptx",
            revision,
            kind: "text",
          });
          if (state.candidateId === null)
            throw new Error("Core did not begin composition");
          return { state, id: state.candidateId };
        },
        update: (revision, candidateId, text) =>
          client.execute({
            operation: "replacePptx",
            revision,
            candidateId,
            text,
            profile,
          }),
        async commit(revision, candidateId, text) {
          if (!text)
            return client.execute({
              operation: "cancelPptx",
              revision,
              candidateId,
            });
          await client.execute({
            operation: "replacePptx",
            revision,
            candidateId,
            text,
            profile,
          });
          return client.execute({
            operation: "finishPptx",
            revision,
            candidateId,
            profile,
          });
        },
        cancel: (revision, candidateId) =>
          client.execute({ operation: "cancelPptx", revision, candidateId }),
        replace: (revision, text, inputGroup) =>
          client.execute({
            operation: "replacePptx",
            revision,
            text,
            profile,
            inputGroup,
          }),
        delete: (revision, direction) =>
          client.execute({
            operation: "deletePptx",
            revision,
            backward: direction === "backward",
            profile,
          }),
        navigate: (revision, direction, extend) =>
          client.execute({
            operation: "navigatePptx",
            revision,
            layoutId: layoutId(),
            direction,
            extend,
          }),
        softBreak: "\u2028",
        nativeEnter: false,
        keepTypingGroupOnNavigation: true,
      },
      {
        ...host,
        limit: () => pptxTextFrameUnits,
        available: () =>
          host.available() && (textSelected() || !!this.pendingSelection),
        enqueue: (operation, kind) => {
          const selection = this.pendingSelection;
          return host.enqueue(async () => {
            if (selection) {
              // The selection precedes this input in the same command queue.
              try {
                await selection;
                if (!textSelected()) return;
              } catch {
                return;
              }
            }
            if (kind === "composition" || textSelected()) await operation();
          }, kind);
        },
      },
    );
    target.addEventListener("blur", () => this.endGroup(), { signal });
  }

  /** Admit native keystrokes while the requested text selection reaches the core. */
  focusForSelection(selection: Promise<void>): Promise<void> {
    this.pendingSelection = selection;
    this.target.focus({ preventScroll: true });
    return selection.finally(() => {
      if (this.pendingSelection === selection)
        this.pendingSelection = undefined;
    });
  }
}
