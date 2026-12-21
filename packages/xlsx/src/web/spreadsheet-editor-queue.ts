import { CommandQueue } from "@wasmoffice/web-core/command-queue";
import type { XlsxQuery } from "../core/xlsx.js";
import type { XlsxClient } from "./xlsx.js";
import { requireCellCompositionEnd } from "./spreadsheet-input.js";

export function createWorkbookRecovery(
  client: () => XlsxClient,
  queue: SpreadsheetEditorQueue,
  host: {
    state(): XlsxQuery;
    blocked(): boolean;
    composing(): boolean;
    hasDraft(): boolean;
    recover(action: () => Promise<void>): Promise<void>;
    install(state: XlsxQuery, clearRecovery?: boolean): Promise<void>;
  },
) {
  const refresh = (redo?: boolean, verify?: () => void) => {
    const apply = () =>
      queue.run(async () => {
        if (redo !== undefined) {
          requireCellCompositionEnd(host.composing());
          if (host.hasDraft())
            throw new Error(
              "Finish or cancel the draft before workbook history",
            );
        }
        const initialRevision = host.state().revision;
        let state =
          redo === undefined || host.blocked()
            ? await client().execute({ operation: "queryXlsx" })
            : host.state();
        if (redo !== undefined) {
          if (verify && state.revision !== initialRevision) {
            throw new Error("Document target changed before command execution");
          }
          verify?.();
          state = await client().execute({
            operation: redo ? "redoXlsx" : "undoXlsx",
            revision: state.revision,
          });
        }
        queue.viewportGeneration++;
        await host.install(state);
      }, true);
    return redo === undefined || host.blocked() ? host.recover(apply) : apply();
  };
  const select = (sheet: string) =>
    queue.run(async () => {
      const { revision } = await client().execute({ operation: "queryXlsx" });
      const state = await client().execute({
        operation: "selectXlsx",
        revision,
        sheet,
        range: "A1",
      });
      queue.viewportGeneration++;
      await host.install(state, false);
    }, true);
  return {
    undo: (verify?: () => void) => refresh(false, verify),
    redo: (verify?: () => void) => refresh(true, verify),
    refresh: () => refresh(),
    select,
  };
}

export class SpreadsheetEditorQueue extends CommandQueue {
  viewportGeneration = 0;
  private frame = 0;
  private rendering = false;
  private viewportRequest: AbortController | undefined;

  constructor(
    private readonly state: () => {
      closed: boolean;
      paused: boolean;
      blocked: boolean;
    },
    private readonly render: (signal: AbortSignal) => Promise<void>,
    private readonly publish: () => void,
    private readonly report: (error: unknown) => void,
  ) {
    super(64, () => new Error("Spreadsheet command queue exceeds budget"));
  }

  run<T>(
    action: () => Promise<T>,
    recovery = false,
    output = false,
    nonBlocking: boolean | "viewport" = false,
  ): Promise<T> {
    const { closed, paused, blocked } = this.state();
    if (closed)
      return Promise.reject(new Error("Spreadsheet editor is disposed"));
    if ((paused && !output) || (blocked && !recovery && !output))
      return Promise.reject(
        new Error(
          paused ? "Editor input is paused" : "Refresh or undo before editing",
        ),
      );
    if (!nonBlocking && !output && this.viewportRequest) {
      this.viewportGeneration++;
      this.viewportRequest.abort();
    }
    const publish = () => {
      if (nonBlocking !== "viewport") this.publish();
    };
    return this.enqueue(
      async () => {
        try {
          return await action();
        } catch (error) {
          if (
            !output &&
            !(error instanceof DOMException && error.name === "AbortError")
          )
            this.report(error);
          throw error;
        }
      },
      publish,
      publish,
      nonBlocking,
    );
  }

  read<T>(
    action: () => Promise<T>,
    commit: (() => Promise<void>) | undefined,
    nonBlocking: boolean,
  ): Promise<T> {
    if (!commit) return this.run(action, false, false, "viewport");
    return this.run(
      async () => {
        await commit();
        return action();
      },
      false,
      false,
      nonBlocking,
    );
  }

  request(): void {
    const { closed, paused } = this.state();
    if (closed || paused) return;
    this.viewportGeneration++;
    this.viewportRequest?.abort();
    if (this.frame || this.rendering) return;
    this.frame = requestAnimationFrame(() => {
      this.frame = 0;
      this.rendering = true;
      const generation = this.viewportGeneration;
      void this.run(
        async () => {
          if (generation !== this.viewportGeneration) return;
          const request = new AbortController();
          this.viewportRequest = request;
          try {
            await this.render(request.signal);
          } finally {
            this.viewportRequest = undefined;
          }
        },
        true,
        false,
        "viewport",
      )
        .catch(this.report)
        .finally(() => {
          this.rendering = false;
          if (generation !== this.viewportGeneration) this.request();
        });
    });
  }

  zoom(
    value: number,
    minimum: number,
    apply: () => Promise<void>,
  ): Promise<void> {
    if (!Number.isFinite(value) || value < minimum || value > 4)
      return Promise.reject(new Error("Invalid zoom"));
    return this.run(() => {
      this.viewportGeneration++;
      return apply();
    }, true);
  }

  disposeViewport(): void {
    cancelAnimationFrame(this.frame);
    this.viewportRequest?.abort();
  }
}
