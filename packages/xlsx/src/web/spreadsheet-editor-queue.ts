import { CommandQueue } from "@open-document/web-core/command-queue";

export class SpreadsheetEditorQueue extends CommandQueue {
  viewportGeneration = 0;
  private frame = 0;
  private rendering = false;

  constructor(
    private readonly state: () => {
      closed: boolean;
      paused: boolean;
      blocked: boolean;
    },
    private readonly render: () => Promise<void>,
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
    const publish = () => {
      if (nonBlocking !== "viewport") this.publish();
    };
    return this.enqueue(
      async () => {
        try {
          return await action();
        } catch (error) {
          this.report(error);
          throw error;
        }
      },
      publish,
      publish,
      nonBlocking,
    );
  }

  request(): void {
    const { closed, paused, blocked } = this.state();
    if (closed || paused || blocked) return;
    this.viewportGeneration++;
    if (this.frame || this.rendering) return;
    this.frame = requestAnimationFrame(() => {
      this.frame = 0;
      this.rendering = true;
      const generation = this.viewportGeneration;
      void this.run(this.render, false, false, "viewport")
        .catch(this.report)
        .finally(() => {
          this.rendering = false;
          if (generation !== this.viewportGeneration) this.request();
        });
    });
  }

  disposeViewport(): void {
    cancelAnimationFrame(this.frame);
  }
}
