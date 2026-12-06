import { DocumentError } from "@open-document/wasm/abi/session";
import type { PptxQuery, PptxSlideEdit } from "../core/pptx.js";
import { PresentationInputError } from "./presentation-input-error.js";
import type { PptxClient } from "./pptx.js";

export class PresentationNotes {
  private draft: { slide: string; text: string } | undefined;

  private composingSlide: string | undefined;

  get composing(): boolean {
    return this.composingSlide !== undefined;
  }

  inputState(canvasComposing = false) {
    return {
      draft: this.pending,
      composition: this.composing || canvasComposing,
    };
  }

  beginComposition(slide: string): void {
    if (this.host.editable() && this.host.state().slide === slide) {
      this.composingSlide = slide;
      this.host.publish();
    }
  }

  endComposition(slide: string, value?: string): void {
    if (this.composingSlide !== slide) return;
    this.composingSlide = undefined;
    if (value !== undefined) this.update(slide, value);
    this.host.publish();
  }

  constructor(
    private readonly client: PptxClient,
    private readonly profile: Record<string, string>,
    private readonly host: {
      state(): PptxQuery;
      editable(): boolean;
      publish(): void;
      enqueue(operation: () => Promise<void>): Promise<void>;
      changed(state: PptxQuery): Promise<void>;
    },
  ) {}

  get pending(): boolean {
    return this.draft !== undefined;
  }

  get text(): string {
    const state = this.host.state();
    return this.draft?.slide === state.slide
      ? this.draft.text
      : state.notes.text;
  }

  update(slide: string, text: string): void {
    const state = this.host.state();
    if (
      this.composing ||
      !this.host.editable() ||
      state.slide !== slide ||
      state.notes.reason
    )
      return;
    this.draft = text === state.notes.text ? undefined : { slide, text };
    this.host.publish();
  }

  cancel(): void {
    this.draft = undefined;
    this.host.publish();
  }

  commit(slide: string): Promise<void> {
    if (!this.host.editable() || this.draft?.slide !== slide)
      return Promise.resolve();
    return this.host.enqueue(async () => {
      if (this.draft?.slide === slide) await this.flush();
    });
  }

  clear(slide: string): Promise<void> {
    if (!this.host.editable()) return Promise.resolve();
    return this.host.enqueue(async () => {
      const state = this.host.state();
      if (state.slide !== slide || state.notes.reason) return;
      this.update(slide, "");
      await this.flush();
    });
  }

  async flushRevision(
    expected: number | undefined,
    action?: PptxSlideEdit["action"],
    slide?: string,
  ): Promise<number> {
    const state = this.host.state();
    const revision = state.revision;
    if (
      action === "animations" &&
      ((slide !== undefined && slide !== state.slide) ||
        (expected !== undefined && expected !== revision))
    )
      throw new PresentationInputError(
        "The animation list changed. Try again on the current slide.",
      );
    if (expected !== undefined && expected !== revision) return expected;
    if (
      action !== undefined &&
      ![
        "add",
        "copy",
        "delete",
        "sectionDelete",
        "notes",
        "addLayout",
        "copyLayout",
        "deleteLayout",
        "addMaster",
        "copyMaster",
        "deleteMaster",
      ].includes(action)
    )
      return revision;
    await this.flush();
    return this.host.state().revision;
  }

  async flush(): Promise<void> {
    const draft = this.draft;
    if (!draft) return;
    const state = this.host.state();
    if (draft.slide !== state.slide)
      throw new PresentationInputError(
        "Speaker notes draft belongs to another slide",
      );
    let next: PptxQuery;
    try {
      next = await this.client.execute({
        operation: "editPptxSlides",
        revision: state.revision,
        slide: draft.slide,
        change: { action: "notes", text: draft.text },
        profile: this.profile,
      });
    } catch (error) {
      if (
        (error instanceof DocumentError &&
          ["invalid-text", "limit-exceeded", "protected-content"].includes(
            error.code,
          )) ||
        (error instanceof Error && error.message === "Invalid slide notes")
      )
        throw new PresentationInputError(error.message, { cause: error });
      throw error;
    }
    if (this.draft === draft) this.draft = undefined;
    await this.host.changed(next);
  }
}
