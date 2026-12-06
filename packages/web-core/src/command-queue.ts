/** Bounded serialization shared by document hosts; recovery barriers bypass admission. */
export class CommandQueue {
  private tail: Promise<void> = Promise.resolve();
  private count = 0;
  private nonBlockingCount = 0;
  private viewportCount = 0;
  private epoch = 0;

  constructor(
    private readonly limit: number,
    private readonly overflow: () => Error,
  ) {}

  get pending(): number {
    return this.count;
  }

  get pendingDocumentCommands(): number {
    return this.count - this.viewportCount;
  }

  get blocking(): number {
    return this.count - this.nonBlockingCount;
  }

  get generation(): number {
    return this.epoch;
  }

  invalidate(): void {
    this.epoch++;
  }

  whenIdle(): Promise<void> {
    return this.tail;
  }

  enqueue<T>(
    operation: () => Promise<T>,
    started: () => void,
    settled: (result: PromiseSettledResult<void>) => void,
    nonBlocking: boolean | "viewport" = false,
  ): Promise<T> {
    if (this.count >= this.limit) return Promise.reject(this.overflow());
    this.count++;
    if (nonBlocking) this.nonBlockingCount++;
    if (nonBlocking === "viewport") this.viewportCount++;
    const result = this.tail.then(operation);
    const finish = (outcome: PromiseSettledResult<void>) => {
      this.count--;
      if (nonBlocking) this.nonBlockingCount--;
      if (nonBlocking === "viewport") this.viewportCount--;
      settled(outcome);
    };
    this.tail = result.then(
      () => finish({ status: "fulfilled", value: undefined }),
      (reason: unknown) => finish({ status: "rejected", reason }),
    );
    started();
    return result;
  }

  /** Serialize recovery after accepted work without consuming an input slot. */
  barrier<T>(operation: () => Promise<T>): Promise<T> {
    const result = this.tail.then(operation);
    this.tail = result.then(
      () => {},
      () => {},
    );
    return result;
  }
}
